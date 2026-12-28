import Foundation

/// A pretend server that lives in memory and never opens a connection. Tests
/// use it, and so does the sample ledger, which is why release builds have it.
///
/// It keeps the server's rules, the ones in `backend/supabase/migrations`, and
/// is meant to be exactly as strict: a visit reaches friends two hours after
/// the server first had it and its photo unless it was a day old by then, a
/// phone that hasn't heard of the last word on who sees a visit can't widen
/// it, a starter place has to be in the
/// catalogue, an Apple place is an identifier and nothing else, a deleted
/// visit is blanked, only connected people's profiles are sent, each person
/// has daily limits, a pending request gives nothing, friendships are mutual,
/// a block hides both people from each other, a visit for close friends isn't
/// there for anyone else, and nothing is read without a session. A test holds its numbers and word lists against the SQL.
///
/// One instance is one server. `phone(_:)` gives each pretend device its own
/// session; the actor itself answers as the phone named `thisPhone`.
public actor ScriptedSocial: SocialBackend {
    /// What was asked of the server, without anything that was said.
    public enum Call: Hashable, Sendable {
        case signIn, signOut, saveProfile, agree, exportMe, deleteAccount
        case push(SharedVisit.ID)
        case upload(String)
        case removePhotos
        case registerPushToken, removePushToken
        case setCloseFriend, savePushChoices
        case changes
        case fetch(String)
        case handleStatus, setAvatar, setFindable
        case findProfiles, invitedProfile, requestFriend, acceptFriend, removeFriend, block, unblock, blockedProfiles, report
        case together
        case savePlan, answerPlan, settlePlan, cancelPlan, leavePlan, sayInPlan, removePlanLine
        case leaveNote, openNote, thankNote, removeNote, sendReply, removeReply, setFavourites
    }

    /// Who is already on the server when it starts.
    public enum Cast: Sendable {
        /// Nobody.
        case none
        /// Seven invented people. Whoever makes a profile finds three of them
        /// as friends, a request from one, a request of their own to another,
        /// and two strangers to search for.
        case sample
    }

    /// The server's limits, by the names and numbers of `private.limits`.
    public struct Limits: Hashable, Sendable {
        public var reportsPerDay = 20
        public var friendRequestsPerDay = 30
        public var placeUpsertsPerDay = 500
        public var profileSearchesPerDay = 100
        public var handleChecksPerDay = 500
        /// A handle can change again only after this many days, and one given up is held this long.
        public var handleChangeWaitDays = 30
        public var handleHoldDays = 90
        /// The same person can be asked again only after this many days.
        public var friendRequestWaitDays = 7
        /// Files one person may hold.
        public var storedObjects = 4000
        /// A deleted visit is removed for good after this many days.
        public var tombstoneDays = 30
        public var plansPerDay = 20
        public var notesPerDay = 20
        public var repliesPerDay = 200
        public var visitsPerDay = 3000
        public var reactionsPerDay = 500
        public var blocksPerDay = 200
        /// Places put on the list of where to go. The app keeps that list to itself.
        public var savesPerDay = 1000
        /// What tells others of a plan: another time, another answer, somebody asked.
        public var planNoticesPerDay = 60
        /// Short lines on plans.
        public var planLinesPerDay = 200
        /// A line that was taken back can still be reported for this many days.
        public var removedLineDays = 30

        public init() {}

        public static let standard = Limits()

        /// As the SQL names them.
        public var byName: [String: Int] {
            [
                "reports_per_day": reportsPerDay, "friend_requests_per_day": friendRequestsPerDay,
                "place_upserts_per_day": placeUpsertsPerDay, "profile_searches_per_day": profileSearchesPerDay,
                "friend_request_wait_days": friendRequestWaitDays, "stored_objects": storedObjects, "tombstone_days": tombstoneDays,
                "handle_checks_per_day": handleChecksPerDay, "handle_change_wait_days": handleChangeWaitDays, "handle_hold_days": handleHoldDays,
                "plans_per_day": plansPerDay, "notes_per_day": notesPerDay, "replies_per_day": repliesPerDay,
                "visits_per_day": visitsPerDay, "reactions_per_day": reactionsPerDay, "blocks_per_day": blocksPerDay, "saves_per_day": savesPerDay,
                "plan_notices_per_day": planNoticesPerDay, "plan_lines_per_day": planLinesPerDay, "removed_line_days": removedLineDays,
            ]
        }
    }

    public static let thisPhone = "this-phone"
    /// As on the server: friends see a visit this long after the latest of
    /// when it happened, when the server first had it, and when its photo
    /// last changed.
    public static let visibilityDelay: TimeInterval = 2 * 3600
    /// One that is older than this when it is first sent doesn't wait: it says
    /// nothing of where anybody is now.
    public static let oldEnough: TimeInterval = 24 * 3600

    // MARK: - State

    struct Profile {
        var handle: String
        var displayName: String
        var avatarPath: String?
        var createdAt: Date
        var about = ""
        var isFindable = true
        var consentVersion = 1
    }

    struct Pair: Hashable {
        var a: SocialProfile.ID
        var b: SocialProfile.ID

        init(_ one: SocialProfile.ID, _ other: SocialProfile.ID) {
            a = min(one.rawValue, other.rawValue) == one.rawValue ? one : other
            b = a == one ? other : one
        }

        func has(_ id: SocialProfile.ID) -> Bool { a == id || b == id }
        func other(than id: SocialProfile.ID) -> SocialProfile.ID { a == id ? b : a }
    }

    struct Bond {
        var requestedBy: SocialProfile.ID
        var status: Friendship.Status
        var createdAt: Date
        var acceptedAt: Date?
    }

    struct Block: Hashable {
        var blocker: SocialProfile.ID
        var blocked: SocialProfile.ID
    }

    struct PlaceRow {
        var id: SharedPlace.ID
        /// A starter place as the catalogue has it; an Apple place as its
        /// identifier and a city; a manual place as its maker named it.
        var reference: PlaceReference
        /// Only a manual place has a maker. Nobody is "first" at a shared one.
        var createdBy: SocialProfile.ID?
        var createdAt: Date
    }

    struct VisitRow {
        var id: SharedVisit.ID
        var userID: SocialProfile.ID
        /// None once deleted.
        var placeID: SharedPlace.ID?
        var visitedAt: Date
        var note: String?
        var photoPath: String?
        var thumbPath: String?
        /// The author's own, kept only at an Apple place.
        var latitude: Double?
        var longitude: Double?
        var placeLabel: String?
        /// When the server first had the row, and when its photo last changed.
        var createdAt: Date
        var photoChangedAt: Date
        var visibleAt: Date
        /// Friends could read it at some time, whatever `visibleAt` says since.
        var wasVisible = false
        var updatedAt: Date
        var deletedAt: Date?
        var hiddenAt: Date?
        var audience = SharedVisit.Audience.friends
        /// Raised whenever `audience` or `deletedAt` changes.
        var revision = 1
        /// Deleted so long ago that friends aren't told any more. The owner's phones always are.
        var isExpired = false

        /// It was old enough when it came, and its photo is still the one it came with.
        var didNotWait: Bool { visibleAt < createdAt + ScriptedSocial.visibilityDelay }
    }

    /// What one person wants to be told, and the friends nothing is told of.
    struct Notices {
        var choices: PushChoices
        var silent: [SocialProfile.ID] = []
    }

    private struct Given: Hashable {
        var user: SocialProfile.ID
        var kind = Reaction.Kind.paw
    }

    struct ReportRow {
        /// None once the reporter's account is gone; the report then only counts.
        var reporter: SocialProfile.ID?
        var type: SocialReport.TargetType
        var target: String
        /// Whose visit or profile it is.
        var owner: SocialProfile.ID
        /// The picture it is about. It stays while the report is open.
        var picture: String?
        var isOpen = true
    }

    private struct StoredFile {
        var data: Data
        var storedAt: Date
    }

    enum Limited: String {
        case reports, friendRequests, placeUpserts, profileSearches, handleChecks, plans, notes, replies, visits, reactions, blocks, planNotices, planLines
    }

    private struct Spend: Hashable {
        var user: SocialProfile.ID
        var what: Limited
        /// Days since 1970, UTC.
        var day: Int
    }

    private struct Ask: Hashable {
        var requester: SocialProfile.ID
        var asked: SocialProfile.ID
    }

    /// Everyone who ever signed in, with a profile or not yet.
    private var people: [SocialProfile.ID: Profile?] = [:]
    var bonds: [Pair: Bond] = [:]
    var blocks: [Block: Date] = [:]
    var places: [PlaceRow] = []
    private var placeCount = 0
    /// The cities the starter catalogue has. An Apple place keeps no other.
    private var seedCities: Set<String> = []
    var visits: [SharedVisit.ID: VisitRow] = [:]
    private var reactions: [SharedVisit.ID: [Given: Date]] = [:]
    /// Handles people gave up, by handle.
    private var oldHandles: [String: (user: SocialProfile.ID, at: Date)] = [:]
    /// Handles of deleted accounts, since when. Nothing says whose they were.
    private var retiredHandles: [String: Date] = [:]
    var reports: [ReportRow] = []
    private var files: [String: StoredFile] = [:]
    private var spent: [Spend: Int] = [:]
    private var asks: [Ask: Date] = [:]
    public private(set) var limits: Limits
    /// Plans, notes, replies and favourites: `ScriptedSocial+Together`.
    var world = TogetherWorld()
    /// People the owner suspended.
    var suspended: Set<SocialProfile.ID> = []
    private var pushTokens: [String: PushRegistration] = [:]
    /// By whose list it is: who is on it, and since when.
    private var closeLists: [SocialProfile.ID: [SocialProfile.ID: Date]] = [:]
    /// By viewer: visits they could read and can't any more, though others can.
    private var takenBack: [SocialProfile.ID: [SharedVisit.ID: Date]] = [:]
    private var notices: [SocialProfile.ID: Notices] = [:]
    /// Which person each pretend device is signed in as.
    private var sessions: [String: SocialProfile.ID] = [:]

    private let cast: [SamplePerson]
    private var castIDs: Set<SocialProfile.ID> = []

    // MARK: - Clock and script

    public private(set) var now: Date
    /// Every write gets a later time than the one before, as on a real clock.
    private var lastStamp: Date
    /// Changes younger than this wait for the next read. The real server holds
    /// back two seconds; the default here is none, so a fixed clock works.
    private let settle: TimeInterval
    private var delay: Duration
    /// What `deleteAccount` says of Apple.
    private var appleOutcome = AppleOutcome.revoked

    public private(set) var calls: [Call] = []
    private var isOffline = false
    private var refusals: (count: Int, error: SocialError) = (0, .refused)
    private var lostReplies = 0
    private var rule: (@Sendable (Call, Int) -> SocialError?)?

    /// Whether Apple hears of the next account that is deleted.
    public func setAppleOutcome(_ outcome: AppleOutcome) { appleOutcome = outcome }

    /// The owner has looked at every report.
    public func closeReports() { for index in reports.indices { reports[index].isOpen = false } }

    /// Which agreement somebody said yes to, as if in an earlier version.
    func setConsentVersion(_ version: Int, of user: SocialProfile.ID) { people[user]??.consentVersion = version }

    /// - Parameters:
    ///   - now: The server's clock. It moves only when told to, so the same
    ///     date always gives the same pretend friends and visits.
    ///   - catalogue: The starter places the server was loaded with, as the
    ///     owner loads the real one. A phone can point at one of these and at
    ///     no other starter place. Most of the pretend friends' visits are at
    ///     them; without a catalogue they are all at invented places.
    ///   - settle: How long a change is left out of what is read. The real
    ///     server's two seconds need a clock that is moved between writing and reading.
    public init(
        now: Date, catalogue: SeedCatalogue = .empty, cast: Cast = .sample, limits: Limits = .standard, settle: TimeInterval = 0,
        delay: Duration = .zero
    ) {
        self.now = now
        self.settle = settle
        self.delay = delay
        self.limits = limits
        lastStamp = now
        // Loaded long before anyone signed in.
        places = catalogue.places.enumerated().map { index, seed in
            PlaceRow(id: .init(SocialPaths.uuid(named: "place.\(index)")), reference: Self.reference(seed), createdBy: nil, createdAt: now - 365 * 86_400)
        }
        seedCities = Set(catalogue.places.map(\.city.rawValue))
        switch cast {
        case .none:
            self.cast = []
        case .sample:
            self.cast = Self.samplePeople
            let world = Self.sampleWorld(now: now, catalogue: catalogue, places: places)
            people = world.people
            castIDs = Set(world.people.keys)
            places = world.places
            visits = world.visits
            reactions = world.reactions
        }
        placeCount = places.count
    }

    /// A starter place as the server holds it once the catalogue is loaded.
    private static func reference(_ seed: SeedPlace) -> PlaceReference {
        PlaceReference(
            provider: .seed, providerPlaceID: seed.id, name: seed.name.split(whereSeparator: \.isWhitespace).joined(separator: " "),
            coordinate: seed.coordinate, city: seed.city.rawValue, category: seed.category.rawValue
        )
    }

    public func setNow(_ date: Date) { now = date }
    public func advance(by interval: TimeInterval) { now += interval }

    /// The owner changed a limit.
    public func setLimits(_ limits: Limits) { self.limits = limits }

    /// No call gets through until this is turned off again.
    public func setOffline(_ offline: Bool) { isOffline = offline }

    /// The next `count` calls fail with `error` and change nothing.
    public func refuse(next count: Int, with error: SocialError = .refused) { refusals = (count, error) }

    /// The next `count` calls that change something are carried out, and the
    /// answer is then lost: the phone sees `.offline`, as after a crash or a
    /// dropped connection.
    public func loseReplies(next count: Int) { lostReplies = count }

    /// Fails a call when `rule` returns an error. It gets the call and how
    /// many came before it. `nil` clears the rule.
    public func fail(_ rule: (@Sendable (Call, Int) -> SocialError?)?) { self.rule = rule }

    public func forgetCalls() { calls = [] }

    /// Another pretend device on the same server.
    public nonisolated func phone(_ name: String) -> Phone { Phone(server: self, name: name) }

    /// The person a credential signs in as, known before anyone signs in.
    public static func userID(for identityToken: String) -> SocialProfile.ID {
        .init(SocialPaths.uuid(named: "person." + identityToken))
    }

    // MARK: - Looking inside, for tests

    /// A person's visits as the server holds them, deleted ones left out,
    /// whoever may or may not see them.
    public func rows(of user: SocialProfile.ID) -> [SharedVisit] {
        visits.values.filter { $0.userID == user && $0.deletedAt == nil }.sorted { $0.id.rawValue < $1.id.rawValue }.map { shared($0, for: user) }
    }

    public func deletedVisitIDs() -> [SharedVisit.ID] {
        visits.values.filter { $0.deletedAt != nil }.map(\.id).sorted { $0.rawValue < $1.rawValue }
    }

    /// What the server still holds of a deleted visit. Its place identifier
    /// is empty when the row has none.
    public func deletedRow(_ id: SharedVisit.ID) -> SharedVisit? {
        guard let row = visits[id], row.deletedAt != nil else { return nil }
        return shared(row, for: row.userID)
    }

    /// The phones that get pushes for this person.
    public func pushDevices(of user: SocialProfile.ID) -> [String] {
        pushTokens.keys.filter { $0.hasPrefix(user.rawValue + "/") }.map { String($0.dropFirst(user.rawValue.count + 1)) }.sorted()
    }

    /// What the server was told about this person's notices.
    public func noticesOnServer(of user: SocialProfile.ID) -> (choices: PushChoices, silent: [SocialProfile.ID])? {
        notices[user].map { ($0.choices, $0.silent) }
    }

    public func storedPaths() -> [String] { files.keys.sorted() }

    /// Every place row, as the server holds it.
    public func storedPlaces() -> [SharedPlace] {
        places.sorted { $0.id.rawValue < $1.id.rawValue }.map { SharedPlace(id: $0.id, reference: $0.reference) }
    }

    /// Reports about a person or their visits: how many, and how many still
    /// say who made them.
    public func reportCounts(about owner: SocialProfile.ID? = nil) -> (all: Int, named: Int) {
        let rows = reports.filter { owner == nil || $0.owner == owner }
        return (rows.count, rows.filter { $0.reporter != nil }.count)
    }

    /// The owner's daily housekeeping, as `purge_expired()`: of visits deleted
    /// longer ago than the limit friends hear nothing more, and places nothing
    /// points at and yesterday's counters go. That a visit is gone stays for
    /// its owner as long as the account, so that a phone which was away for
    /// longer doesn't share it again. A report waits for the owner, whatever
    /// became of what it is about. Returns how many visits it was.
    @discardableResult
    public func purgeExpired() -> Int {
        let line = clock - Double(limits.tombstoneDays) * 86_400
        let expired = visits.values.filter { !$0.isExpired && ($0.deletedAt ?? .distantFuture) < line }.map(\.id)
        for id in expired {
            // Whose it was, its revision and when it was deleted.
            visits[id]?.isExpired = true
            visits[id]?.wasVisible = false
            visits[id]?.hiddenAt = nil
            reactions[id] = nil
        }
        let today = Self.day(clock)
        spent = spent.filter { $0.key.day >= today }
        asks = asks.filter { $0.value >= clock - 90 * 86_400 }
        world.purge(before: clock - SharedPlan.staysAfter, linesBefore: clock - Double(limits.removedLineDays) * 86_400)
        retiredHandles = retiredHandles.filter { $0.value >= clock - Double(limits.handleHoldDays) * 86_400 }
        purgeOrphanPlaces()
        return expired.count
    }

    /// A manual place whose maker is gone goes at once, any other manual or
    /// Apple place after a day, when no visit is at it.
    private func purgeOrphanPlaces() {
        let used = Set(visits.values.compactMap(\.placeID)).union(world.usedPlaces)
        places.removeAll { place in
            guard !used.contains(place.id), place.reference.provider != .seed else { return false }
            return (place.reference.provider == .manual && place.createdBy == nil) || place.createdAt < clock - 86_400
        }
    }

    // MARK: - Session

    func begin(_ call: Call) async throws {
        let index = calls.count
        calls.append(call)
        if isOffline { throw SocialError.offline }
        if let error = rule?(call, index) { throw error }
        if refusals.count > 0 {
            refusals.count -= 1
            throw refusals.error
        }
        if delay > .zero {
            do { try await Task.sleep(for: delay) } catch { throw SocialError.offline }
        }
    }

    /// The end of a call that changed something.
    func finish() throws {
        guard lostReplies > 0 else { return }
        lostReplies -= 1
        throw SocialError.offline
    }

    func user(on device: String) throws -> SocialProfile.ID {
        guard let id = sessions[device], people[id] != nil else { throw SocialError.signedOut }
        return id
    }

    func profile(of id: SocialProfile.ID) -> Profile? { people[id] ?? nil }

    /// The person behind a write. Someone suspended can only read their own,
    /// sign out and delete the account.
    private func writer(on device: String) throws -> SocialProfile.ID {
        let id = try user(on: device)
        guard !suspended.contains(id) else { throw SocialError.refused }
        return id
    }

    /// A session and a profile, which every write but the profile itself needs.
    func member(on device: String) throws -> SocialProfile.ID {
        let id = try writer(on: device)
        guard profile(of: id) != nil else { throw SocialError.refused }
        return id
    }

    func session(on device: String) -> SocialSession? {
        guard let id = sessions[device], people[id] != nil else { return nil }
        let profile = profile(of: id)
        return SocialSession(
            userID: id, handle: profile?.handle, displayName: profile?.displayName, joinedAt: profile?.createdAt, isFindable: profile?.isFindable,
            consentVersion: profile?.consentVersion
        )
    }

    func signIn(with credential: AppleCredential, on device: String) async throws -> SocialSession {
        try await begin(.signIn)
        guard !credential.identityToken.isEmpty, !credential.nonce.isEmpty else { throw SocialError.refused }
        let id = Self.userID(for: credential.identityToken)
        if people[id] == nil { people[id] = .some(nil) }
        sessions[device] = id
        try finish()
        let profile = profile(of: id)
        return SocialSession(
            userID: id, handle: profile?.handle, displayName: profile?.displayName, joinedAt: profile?.createdAt, isFindable: profile?.isFindable,
            consentVersion: profile?.consentVersion
        )
    }

    /// The phone forgets its session whether or not the server heard.
    func signOut(on device: String) async throws {
        defer { sessions[device] = nil }
        try await begin(.signOut)
    }

    func saveProfile(_ draft: ProfileDraft, on device: String) async throws -> SocialProfile {
        try await begin(.saveProfile)
        let id = try writer(on: device)
        let handle = draft.handle.lowercased()
        guard handle.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil, !Self.hasBannedWord(handle, .handle) else { throw SocialError.refused }
        let name = draft.displayName
        guard (1...SocialProfile.nameLimit).contains(ServerText.length(name)), name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !Self.hasBannedWord(name, .name) else { throw SocialError.refused }
        let about = draft.about.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        guard ServerText.fits(about ?? "", SocialProfile.aboutLimit), !Self.hasBannedWord(about ?? "", .text) else { throw SocialError.refused }
        guard !people.contains(where: { $0.key != id && $0.value?.handle == handle }) else { throw SocialError.conflict }
        let old = profile(of: id)
        if old?.handle != handle {
            guard !isHeld(handle, from: id) else { throw SocialError.conflict }
            if let old {
                guard !mustKeepHandle(id) else { throw SocialError.refused }
                oldHandles[handle] = nil
                oldHandles[old.handle] = (id, clock)
            }
        }
        let isNew = profile(of: id) == nil
        // As on the server: no profile without the two confirmations.
        guard !isNew || draft.isComplete else { throw SocialError.refused }
        people[id] = Profile(
            handle: handle, displayName: name, avatarPath: old?.avatarPath, createdAt: old?.createdAt ?? clock, about: about ?? old?.about ?? "",
            isFindable: old?.isFindable ?? true, consentVersion: old?.consentVersion ?? 1
        )
        if isNew, !castIDs.contains(id) { meetCast(id) }
        try finish()
        return SocialProfile(
            id: id, handle: handle, displayName: name, avatarPath: profile(of: id)?.avatarPath, about: profile(of: id)?.about ?? ""
        )
    }

    private func isHeld(_ handle: String, from id: SocialProfile.ID) -> Bool {
        let line = clock - Double(limits.handleHoldDays) * 86_400
        return oldHandles[handle].map { $0.user != id && $0.at > line } == true || retiredHandles[handle].map { $0 > line } == true
    }

    private func mustKeepHandle(_ id: SocialProfile.ID) -> Bool {
        oldHandles.values.contains { $0.user == id && $0.at > clock - Double(limits.handleChangeWaitDays) * 86_400 }
    }

    func handleStatus(_ handle: String, on device: String) async throws -> HandleStatus {
        try await begin(.handleStatus)
        let me = try user(on: device)
        let asked = handle.trimmingCharacters(in: .whitespaces).lowercased()
        guard asked.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil else { return .notAllowed }
        try spend(.handleChecks, by: me)
        let mine = profile(of: me)?.handle
        if mine == asked { return .yours }
        if Self.hasBannedWord(asked, .handle) { return .notAllowed }
        if people.contains(where: { $0.value?.handle == asked }) || isHeld(asked, from: me) { return .taken }
        return mine != nil && mustKeepHandle(me) ? .tooSoon : .free
    }

    func setAvatar(_ path: String?, on device: String) async throws -> SocialProfile {
        try await begin(.setAvatar)
        let me = try member(on: device)
        if let path {
            guard path.hasPrefix(me.rawValue + "/avatar-"), Self.isOwnPath(path, of: me) else { throw SocialError.refused }
        }
        people[me]??.avatarPath = path
        try finish()
        guard let card = card(me) else { throw SocialError.refused }
        return card
    }

    func setFindable(_ isFindable: Bool, on device: String) async throws {
        try await begin(.setFindable)
        let me = try member(on: device)
        people[me]??.isFindable = isFindable
        try finish()
    }

    func agree(_ version: Int, on device: String) async throws {
        try await begin(.agree)
        let me = try member(on: device)
        guard (1...10_000).contains(version) else { throw SocialError.refused }
        let newest = max(version, profile(of: me)?.consentVersion ?? 1)
        people[me]??.consentVersion = newest
        try finish()
    }

    /// As far as a pretend server has anything: the real one's answer is longer.
    func exportMe(on device: String) async throws -> Data {
        struct Export: Encodable {
            var madeAt: Date
            var profile: SocialProfile?
            var visits: [SharedVisit]
            var friends: [SocialProfile]
            var plans: [SharedPlan]
            var notes: [LeftNote]
            var replies: [VisitReply]
        }
        try await begin(.exportMe)
        let me = try user(on: device)
        let shared = sharedState(for: me)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        let export = Export(
            madeAt: clock, profile: card(me), visits: rows(of: me),
            friends: friends(of: me).keys.sorted { $0.rawValue < $1.rawValue }.compactMap(card), plans: shared.plans, notes: shared.notes, replies: shared.replies
        )
        guard let data = try? encoder.encode(export) else { throw SocialError.refused }
        return data
    }

    func deleteAccount(on device: String) async throws -> AppleOutcome {
        try await begin(.deleteAccount)
        let id = try user(on: device)
        for pair in bonds.keys where pair.has(id) { endFriendship(pair) }
        blocks = blocks.filter { $0.key.blocker != id && $0.key.blocked != id }
        for visit in visits.values where visit.userID == id {
            visits[visit.id] = nil
            reactions[visit.id] = nil
            world.removeReplies(at: clock) { $1.visit == visit.id }
        }
        world.remove(id)
        suspended.remove(id)
        // Nobody can take a handle of theirs for a while, not even they.
        for (handle, old) in oldHandles where old.user == id { retiredHandles[handle] = old.at }
        if let handle = profile(of: id)?.handle { retiredHandles[handle] = clock }
        oldHandles = oldHandles.filter { $0.value.user != id }
        for (visitID, given) in reactions where given.keys.contains(where: { $0.user == id }) {
            reactions[visitID] = given.filter { $0.key.user != id }
            touch(visitID)
        }
        files = files.filter { !$0.key.hasPrefix(id.rawValue + "/") }
        pushTokens = pushTokens.filter { !$0.key.hasPrefix(id.rawValue + "/") }
        closeLists[id] = nil
        for owner in closeLists.keys { closeLists[owner]?[id] = nil }
        takenBack[id] = nil
        notices[id] = nil
        // Reports about them and their visits have nothing left to point at.
        // Reports they made stay as a count, without their name.
        reports.removeAll { $0.owner == id }
        for index in reports.indices where reports[index].reporter == id { reports[index].reporter = nil }
        spent = spent.filter { $0.key.user != id }
        asks = asks.filter { $0.key.requester != id && $0.key.asked != id }
        // A manual place stays only while someone else's visit is at it,
        // owned by no one.
        for index in places.indices where places[index].createdBy == id { places[index].createdBy = nil }
        people[id] = nil
        sessions = sessions.filter { $0.value != id }
        purgeOrphanPlaces()
        try finish()
        return appleOutcome
    }

    // MARK: - Up

    func push(_ change: SocialChange, on device: String) async throws {
        try await begin(.push(change.id))
        let me = try member(on: device)
        switch change {
        case .visit(let upload): try write(upload, by: me)
        case .reaction(let change): try react(change, by: me)
        }
        try finish()
    }

    /// Counted as any other push.
    func save(_ visit: VisitUpload, revision: Int?, again: Bool, on device: String) async throws -> Int? {
        try await begin(.push(visit.id))
        try write(visit, revision: revision, again: again, by: try member(on: device))
        try finish()
        return visit.isDeleted ? nil : visits[visit.id]?.revision
    }

    private func write(_ upload: VisitUpload, revision: Int? = nil, again: Bool = false, by me: SocialProfile.ID) throws {
        let existing = visits[upload.id]
        if upload.isDeleted {
            // An update of the row with this id and this owner. No such row,
            // and nothing happens: a tombstone never makes one.
            guard var row = existing, row.userID == me, !row.isExpired else { return }
            let moment = stamp()
            if row.deletedAt == nil {
                // All that is kept of when: whether friends could ever have
                // read it, so that they hear it is gone, or never hear of it.
                row.wasVisible = row.wasVisible || row.visibleAt <= moment
                row.visibleAt = row.wasVisible ? moment : .distantFuture
                row.deletedAt = moment
                row.visitedAt = moment
                row.revision += 1
            }
            row.placeID = nil
            row.note = nil
            row.photoPath = nil
            row.thumbPath = nil
            row.latitude = nil
            row.longitude = nil
            row.placeLabel = nil
            row.updatedAt = moment
            visits[row.id] = row
            reactions[row.id] = nil
            world.removeReplies(at: moment) { $1.visit == row.id }
            return
        }
        guard SocialPaths.isLowercaseUUID(upload.id.rawValue) else { throw SocialError.refused }
        // As the phone does it: the place first, in a call of its own. It
        // stays, and counts against the day, even if the visit is refused.
        let place = try place(for: upload.place, by: me)
        if let existing {
            guard existing.userID == me else { throw SocialError.refused }
            // A phone that hasn't heard of the last word on who sees it doesn't widen that.
            let isWider = existing.deletedAt != nil || (existing.audience == .close && upload.audience == .friends)
            guard !isWider || again || revision == existing.revision else { throw SocialError.visitChanged }
        }
        // Past visits only. A phone whose clock runs fast means now.
        guard upload.visitedAt <= clock + 86_400 else { throw SocialError.refused }
        let visitedAt = min(upload.visitedAt, clock)
        let note = upload.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ServerText.fits(note, VisitUpload.noteLimit), !Self.hasBannedWord(note, .text) else { throw SocialError.refused }
        guard SocialPaths.isPhotoPath(upload.photoPath, user: me, visit: upload.id, thumb: false),
              SocialPaths.isPhotoPath(upload.thumbPath, user: me, visit: upload.id, thumb: true) else { throw SocialError.refused }

        // A spot and a label belong to a visit at an Apple place, where the
        // shared row has neither. Anywhere else they are dropped unread.
        var spot: Coordinate?
        var label: String?
        if place.reference.provider == .apple {
            guard (upload.latitude == nil) == (upload.longitude == nil) else { throw SocialError.refused }
            spot = upload.coordinate
            if let spot, !(-90...90).contains(spot.latitude) || !(-180...180).contains(spot.longitude) { throw SocialError.refused }
            let line = (upload.placeLabel ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard ServerText.fits(line, VisitUpload.labelLimit), !Self.hasBannedWord(line, .text) else { throw SocialError.refused }
            label = line.isEmpty ? nil : line
        }

        if existing?.isExpired != false { try spend(.visits, by: me) }
        let moment = stamp()
        let createdAt = existing.flatMap { $0.isExpired ? nil : $0.createdAt } ?? moment
        // A new row, one brought back after a delete, or another photo: the
        // two hours start again, whatever time the phone gave.
        let isSamePhoto = existing.map { $0.deletedAt == nil && $0.photoPath == upload.photoPath && $0.thumbPath == upload.thumbPath } ?? false
        let photoChangedAt = isSamePhoto ? existing?.photoChangedAt ?? moment : moment
        let waits = max(visitedAt, createdAt, photoChangedAt) + Self.visibilityDelay
        // One that was more than a day old when it first came is there at once.
        // Only then: another date later on doesn't open a visit that waits.
        let visibleAt: Date = if let existing {
            if !isSamePhoto { waits }
            else if existing.visitedAt == visitedAt { existing.visibleAt }
            // Friends have it already. It goes only if it is said to be from just now.
            else if existing.visibleAt <= moment { max(existing.visibleAt, visitedAt + Self.visibilityDelay) }
            else { waits }
        } else { visitedAt < createdAt - Self.oldEnough ? createdAt : waits }
        visits[upload.id] = VisitRow(
            id: upload.id, userID: me, placeID: place.id, visitedAt: visitedAt, note: note.isEmpty ? nil : note,
            photoPath: upload.photoPath, thumbPath: upload.thumbPath, latitude: spot?.latitude, longitude: spot?.longitude, placeLabel: label,
            createdAt: createdAt, photoChangedAt: photoChangedAt,
            visibleAt: visibleAt,
            wasVisible: existing.map { $0.wasVisible || ($0.deletedAt == nil && $0.visibleAt <= moment) } ?? false,
            updatedAt: moment, deletedAt: nil,
            hiddenAt: existing?.hiddenAt, audience: upload.audience,
            revision: existing.map { $0.deletedAt != nil || $0.audience != upload.audience ? $0.revision + 1 : $0.revision } ?? 1
        )
        if let existing, existing.audience == .friends, upload.audience == .close { narrow(upload.id) }
    }

    /// For close friends only from now on. Everyone else who could read it is
    /// told that it is gone, and leaves nothing on it.
    private func narrow(_ id: SharedVisit.ID) {
        guard let visit = visits[id] else { return }
        let others = friends(of: visit.userID).keys.filter { closeLists[visit.userID]?[$0] == nil }
        for viewer in others where visit.wasVisible || visit.visibleAt <= clock { takenBack[viewer, default: [:]][id] = lastStamp }
        for viewer in Set((reactions[id] ?? [:]).keys.map(\.user) + world.replies.values.filter { $0.visit == id }.map(\.guest))
        where viewer != visit.userID && closeLists[visit.userID]?[viewer] == nil { leaveNothing(of: viewer, on: id) }
    }

    /// Takes a person's paws, wants and replies off a visit.
    private func leaveNothing(of person: SocialProfile.ID, on id: SharedVisit.ID) {
        world.removeReplies(at: clock) { $1.visit == id && $1.guest == person }
        guard let given = reactions[id], given.keys.contains(where: { $0.user == person }) else { return }
        reactions[id] = given.filter { $0.key.user != person }
        touch(id)
    }

    func setCloseFriend(_ friend: SocialProfile.ID, _ isClose: Bool, on device: String) async throws {
        try await begin(.setCloseFriend)
        let me = try member(on: device)
        if isClose {
            guard friend != me, canSee(friend, viewer: me) else { throw SocialError.notFound }
            if closeLists[me]?[friend] == nil { closeLists[me, default: [:]][friend] = stamp() }
        } else if let since = closeLists[me]?.removeValue(forKey: friend) {
            let moment = stamp()
            for visit in visits.values where visit.userID == me && visit.audience == .close {
                let couldRead = visit.visibleAt <= clock || (visit.wasVisible && visit.visibleAt - Self.visibilityDelay > since)
                if couldRead, visit.deletedAt == nil && visit.hiddenAt == nil || visit.updatedAt >= since {
                    takenBack[friend, default: [:]][visit.id] = moment
                }
                leaveNothing(of: friend, on: visit.id)
            }
        }
        try finish()
    }

    func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?, on device: String) async throws {
        try await begin(.savePushChoices)
        let me = try member(on: device)
        guard TimeZone(identifier: choices.timeZone) != nil, (0...1439).contains(choices.quietFrom), (0...1439).contains(choices.quietTo),
              (silent ?? []).count <= 1000 else { throw SocialError.refused }
        notices[me] = Notices(choices: choices, silent: silent ?? notices[me]?.silent ?? [])
        try finish()
    }

    /// The place a reference means, as `upsert_place` decides it.
    ///
    /// - A starter place is its identifier alone and must have been loaded:
    ///   a phone can point at one, never make or rename one.
    /// - An Apple place is its identifier and, if the catalogue has that
    ///   city, the city. One row per identifier, with nothing else on it.
    /// - A manual place is the same one only for the same person, name and
    ///   spot. Found again it takes the kind and the spot it is sent with.
    ///
    /// A name, coordinate or kind sent with a starter or Apple identifier is
    /// refused outright.
    func place(for sent: PlaceReference, by me: SocialProfile.ID) throws -> PlaceRow {
        func tidy(_ text: String?) -> String? {
            let line = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return line.isEmpty ? nil : line
        }
        func word(_ text: String?) -> String? {
            let word = (text ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            return word.isEmpty ? nil : word
        }
        let name = tidy(sent.name)
        let city = word(sent.city)
        let category = word(sent.category)

        if sent.provider == .manual {
            guard sent.providerPlaceID == nil, let name, let spot = sent.coordinate else { throw SocialError.refused }
            // What the table itself insists on.
            guard ServerText.fits(name, PlaceReference.nameLimit), (-90...90).contains(spot.latitude), (-180...180).contains(spot.longitude),
                  city.map({ $0.wholeMatch(of: /[a-z][a-z ]{1,39}/) != nil }) ?? true,
                  category.map({ $0.wholeMatch(of: /[a-z][a-z_]{1,39}/) != nil }) ?? true else { throw SocialError.refused }
            let known = places.firstIndex {
                $0.reference.provider == .manual && $0.createdBy == me && $0.reference.name?.lowercased() == name.lowercased()
                    && ($0.reference.coordinate?.distance(to: spot) ?? .infinity) <= 75
            }
            guard known != nil || !Self.hasBannedWord(name, .text) else { throw SocialError.refused }
            try spend(.placeUpserts, by: me)
            if let known {
                let old = places[known].reference
                places[known].reference = PlaceReference(
                    provider: .manual, providerPlaceID: nil, name: old.name, coordinate: spot, city: city ?? old.city, category: category ?? old.category
                )
                // A place reaches friends with the visits there.
                if places[known].reference != old { for visit in visits.values where visit.placeID == places[known].id && visit.userID == me { touch(visit.id) } }
                return places[known]
            }
            let row = PlaceRow(
                id: nextPlaceID(), reference: PlaceReference(provider: .manual, providerPlaceID: nil, name: name, coordinate: spot, city: city, category: category),
                createdBy: me, createdAt: stamp()
            )
            places.append(row)
            return row
        }

        guard let providerID = sent.providerPlaceID, !providerID.trimmingCharacters(in: .whitespaces).isEmpty else { throw SocialError.refused }
        guard name == nil, sent.latitude == nil, sent.longitude == nil, category == nil else { throw SocialError.refused }
        if sent.provider == .seed {
            guard city == nil else { throw SocialError.refused }
            guard let known = places.first(where: { $0.reference.provider == .seed && $0.reference.providerPlaceID == providerID }) else {
                throw SocialError.notFound
            }
            return known
        }
        // Every call counts, found or made, so the limit says nothing about
        // whether somebody has been there before.
        try spend(.placeUpserts, by: me)
        if let known = places.first(where: { $0.reference.provider == .apple && $0.reference.providerPlaceID == providerID }) { return known }
        let row = PlaceRow(
            id: nextPlaceID(),
            reference: PlaceReference(provider: .apple, providerPlaceID: providerID, city: city.flatMap { seedCities.contains($0) ? $0 : nil }),
            createdBy: nil, createdAt: stamp()
        )
        places.append(row)
        return row
    }

    private func nextPlaceID() -> SharedPlace.ID {
        defer { placeCount += 1 }
        return .init(SocialPaths.uuid(named: "place.\(placeCount)"))
    }

    /// Counts one more of `what` for this person today, and refuses the one
    /// past the limit.
    func spend(_ what: Limited, by me: SocialProfile.ID) throws {
        let cap = switch what {
        case .reports: limits.reportsPerDay
        case .friendRequests: limits.friendRequestsPerDay
        case .placeUpserts: limits.placeUpsertsPerDay
        case .profileSearches: limits.profileSearchesPerDay
        case .handleChecks: limits.handleChecksPerDay
        case .plans: limits.plansPerDay
        case .notes: limits.notesPerDay
        case .replies: limits.repliesPerDay
        case .visits: limits.visitsPerDay
        case .reactions: limits.reactionsPerDay
        case .blocks: limits.blocksPerDay
        case .planNotices: limits.planNoticesPerDay
        case .planLines: limits.planLinesPerDay
        }
        let key = Spend(user: me, what: what, day: Self.day(clock))
        guard spent[key, default: 0] < cap else { throw SocialError.tooMany }
        spent[key, default: 0] += 1
    }

    private static func day(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    private func react(_ change: ReactionChange, by me: SocialProfile.ID) throws {
        let given = Given(user: me, kind: change.kind)
        if change.isRemoved {
            guard reactions[change.visitID]?[given] != nil else { return }
            reactions[change.visitID]?[given] = nil
            touch(change.visitID)
            return
        }
        guard let visit = visits[change.visitID], visit.deletedAt == nil, visit.hiddenAt == nil, readable(visit, by: me) else {
            throw SocialError.notFound
        }
        guard reactions[visit.id]?[given] == nil else { return }
        try spend(.reactions, by: me)
        reactions[visit.id, default: [:]][given] = stamp()
        touch(visit.id)
    }

    func uploadPhoto(from file: URL, to path: String, on device: String) async throws {
        try await begin(.upload(path))
        // Only while the profile exists: a session can outlive its account.
        let me = try member(on: device)
        guard Self.isOwnPath(path, of: me) else { throw SocialError.refused }
        guard let data = try? Data(contentsOf: file) else { throw SocialError.notFound }
        guard !data.isEmpty, data.count <= SocialPaths.photoByteLimit else { throw SocialError.refused }
        guard files[path] == nil else { throw SocialError.conflict }
        guard files.keys.count(where: { $0.hasPrefix(me.rawValue + "/") }) < limits.storedObjects else { throw SocialError.refused }
        files[path] = StoredFile(data: data, storedAt: stamp())
        try finish()
    }

    func removePhotos(at paths: [String], on device: String) async throws {
        try await begin(.removePhotos)
        let me = try user(on: device)
        guard paths.allSatisfy({ $0.hasPrefix(me.rawValue + "/") }) else { throw SocialError.refused }
        // The phone isn't told of one that a report is about: it stays until the owner has looked.
        let evidence = Set(reports.filter { $0.isOpen && $0.owner == me }.compactMap(\.picture))
        for path in paths where !evidence.contains(path) { files[path] = nil }
        try finish()
    }

    func registerPushToken(_ registration: PushRegistration, on device: String) async throws {
        try await begin(.registerPushToken)
        let me = try writer(on: device)
        guard registration.deviceID.wholeMatch(of: /[A-Za-z0-9-]{8,64}/) != nil,
              registration.token.wholeMatch(of: /[0-9a-f]{64,200}/) != nil else { throw SocialError.refused }
        // A token belongs to whoever registered it last.
        pushTokens = pushTokens.filter { $0.value.token != registration.token }
        pushTokens["\(me.rawValue)/\(registration.deviceID)"] = registration
        try finish()
    }

    func removePushToken(deviceID: String, on device: String) async throws {
        try await begin(.removePushToken)
        let me = try user(on: device)
        pushTokens["\(me.rawValue)/\(deviceID)"] = nil
        try finish()
    }

    // MARK: - Down

    func changes(after cursor: SocialCursor?, limit: Int, on device: String) async throws -> SocialChanges {
        try await begin(.changes)
        let me = try user(on: device)
        let after = (at: cursor.flatMap { Int64($0.at) } ?? .min, id: cursor?.id ?? "")
        let horizon = Self.micros(clock - settle)
        let friends = friends(of: me)

        // (when it changed for me, which visit, whether it is gone)
        var feed: [(at: Int64, id: SharedVisit.ID, gone: Bool)] = []
        for visit in visits.values {
            if visit.userID == me {
                feed.append((Self.micros(visit.updatedAt), visit.id, visit.deletedAt != nil))
            } else if let since = friends[visit.userID], !visit.isExpired {
                let close = closeLists[visit.userID]?[me]
                if readable(visit, by: me) {
                    // Never behind the cursor when it turns visible, when we became friends, or when I was put on the list.
                    let start = visit.audience == .close ? max(since, close ?? since) : since
                    feed.append((Self.micros(max(visit.updatedAt, visit.visibleAt, start)), visit.id, false))
                } else if visit.audience == .close, close == nil {
                    // Not for me. If it once was, I am told that it is gone and nothing else.
                    if let moment = takenBack[me]?[visit.id] { feed.append((Self.micros(moment), visit.id, true)) }
                } else if let gone = visit.deletedAt ?? visit.hiddenAt, visit.wasVisible || visit.visibleAt <= gone, Self.micros(visit.updatedAt) >= after.at {
                    // Deleted or hidden after friends could see it.
                    feed.append((Self.micros(visit.updatedAt), visit.id, true))
                } else if visit.wasVisible, visit.deletedAt == nil, visit.hiddenAt == nil, visit.visibleAt > clock,
                          max(since, visit.audience == .close ? close ?? since : since) < visit.visibleAt - Self.visibilityDelay {
                    // Another picture: the version friends hold goes now, and this one comes when its two hours are over.
                    feed.append((Self.micros(visit.updatedAt), visit.id, true))
                }
            }
        }
        let size = min(max(limit, 1), 500)
        let page = feed
            .filter { ($0.at, $0.id.rawValue) > (after.at, after.id) && $0.at <= horizon }
            .sorted { ($0.at, $0.id.rawValue) < ($1.at, $1.id.rawValue) }
            .prefix(size)
        let live = page.filter { !$0.gone }.compactMap { visits[$0.id] }

        // My own card and those of people I am connected to: a friend, or a
        // request either way. Someone else who gave a paw to a friend's visit
        // is an identifier in that visit's reactions and nothing more.
        var seen: Set<SocialProfile.ID> = [me]
        seen.formUnion(bonds.keys.filter { $0.has(me) }.map { $0.other(than: me) })
        let rows = live.map { shared($0, for: me) }

        return SocialChanges(
            visits: rows,
            tombstones: page.filter(\.gone).map { .init(id: $0.id, revision: visits[$0.id].flatMap { $0.userID == me ? $0.revision : nil }) },
            places: places.filter { place in live.contains { $0.placeID == place.id } }
                .sorted { $0.id.rawValue < $1.id.rawValue }
                .map { SharedPlace(id: $0.id, reference: $0.reference) },
            profiles: seen.sorted { $0.rawValue < $1.rawValue }.compactMap { id in id == me || !isBlocked(me, id) ? card(id) : nil },
            friendships: bonds.filter { $0.key.has(me) && !isBlocked(me, $0.key.other(than: me)) }
                .sorted { ($0.value.createdAt, $0.key.a.rawValue, $0.key.b.rawValue) < ($1.value.createdAt, $1.key.a.rawValue, $1.key.b.rawValue) }
                .map { pair, bond in
                    Friendship(
                        userID: pair.other(than: me), status: bond.status, isRequestedByMe: bond.requestedBy == me, createdAt: bond.createdAt,
                        acceptedAt: bond.acceptedAt
                    )
                },
            closeFriends: (closeLists[me] ?? [:]).keys.sorted { $0.rawValue < $1.rawValue }, isSuspended: suspended.contains(me),
            nextCursor: page.last.map { SocialCursor(at: String($0.at), id: $0.id.rawValue) } ?? cursor,
            hasMore: page.count == size,
            serverTime: clock
        )
    }

    func fetchPhoto(at path: String, to file: URL, on device: String) async throws {
        try await begin(.fetch(path))
        let me = try user(on: device)
        guard let stored = files[path] else { throw SocialError.notFound }
        let folder = String(path.prefix { $0 != "/" })
        // Someone else's picture: a readable visit must point at it, and the
        // file itself must be two hours old, so a file swapped under the same
        // name is not in front of friends at once.
        // Nor does the file of a visit that didn't wait, if it came with it.
        let isShown = visits.values.contains {
            ($0.photoPath == path || $0.thumbPath == path) && $0.userID.rawValue == folder && readable($0, by: me)
                && (stored.storedAt <= clock - Self.visibilityDelay || ($0.didNotWait && stored.storedAt <= $0.visibleAt))
        }
        // A profile picture is for anyone signed in who isn't blocked.
        let isAvatar = people.contains { $0.value?.avatarPath == path && !isBlocked(me, $0.key) }
        guard folder == me.rawValue || isShown || isAvatar else { throw SocialError.notFound }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A path is used once, so what is there already is the same picture.
            if !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { try stored.data.write(to: file, options: .atomic) }
        } catch {
            throw SocialError.refused
        }
    }

    // MARK: - People

    func findProfiles(handlePrefix: String, on device: String) async throws -> [SocialProfile] {
        try await begin(.findProfiles)
        let me = try user(on: device)
        guard profile(of: me) != nil else { throw SocialError.refused }
        let wanted = handlePrefix.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        guard wanted.count >= 3 else { return [] }
        try spend(.profileSearches, by: me)
        let found = people.keys
            .filter { $0 != me && !isBlocked(me, $0) && (profile(of: $0)?.isFindable == true || bonds[Pair(me, $0)] != nil) }
            .compactMap(card)
            .filter { $0.handle.hasPrefix(wanted) }
            .sorted { ($0.handle != wanted ? 1 : 0, $0.handle) < ($1.handle != wanted ? 1 : 0, $1.handle) }
            .prefix(20)
        return found.map { card in
            var card = card
            // Only to who knows them, or typed their whole handle.
            if card.handle != wanted, bonds[Pair(me, card.id)] == nil { card.about = "" }
            return card
        }
    }

    func invitedProfile(handle: String, on device: String) async throws -> SocialProfile? {
        try await begin(.invitedProfile)
        let me = try user(on: device)
        let wanted = handle.trimmingCharacters(in: .whitespaces).lowercased()
        guard wanted.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil else { return nil }
        try spend(.profileSearches, by: me)
        return people.keys.first { $0 != me && !isBlocked(me, $0) && profile(of: $0)?.handle == wanted }.flatMap(card)
    }

    func requestFriend(_ id: SocialProfile.ID, on device: String) async throws -> Friendship.Status {
        try await begin(.requestFriend)
        let me = try member(on: device)
        guard id != me else { throw SocialError.refused }
        // A blocked profile can't be read, so it is "not found" like any other.
        guard profile(of: id) != nil, !isBlocked(me, id) else { throw SocialError.notFound }
        let pair = Pair(me, id)
        let status: Friendship.Status
        if let bond = bonds[pair] {
            if bond.status == .pending, bond.requestedBy != me { bonds[pair] = accepted(bond) }
            status = bonds[pair]?.status ?? .pending
        } else {
            // A request that was declined can't simply be sent again, and a
            // new request counts against the day.
            let ask = Ask(requester: me, asked: id)
            if let last = asks[ask], last > clock - Double(limits.friendRequestWaitDays) * 86_400 { throw SocialError.askedRecently }
            try spend(.friendRequests, by: me)
            let moment = stamp()
            bonds[pair] = Bond(requestedBy: me, status: .pending, createdAt: moment, acceptedAt: nil)
            asks[ask] = moment
            status = .pending
        }
        try finish()
        return status
    }

    func acceptFriend(_ id: SocialProfile.ID, on device: String) async throws {
        try await begin(.acceptFriend)
        let me = try writer(on: device)
        let pair = Pair(me, id)
        // Only the person who was asked can accept.
        guard let bond = bonds[pair], bond.status == .pending, bond.requestedBy == id else { throw SocialError.notFound }
        bonds[pair] = accepted(bond)
        try finish()
    }

    func removeFriend(_ id: SocialProfile.ID, on device: String) async throws -> Bool {
        try await begin(.removeFriend)
        let me = try writer(on: device)
        let pair = Pair(me, id)
        let existed = bonds[pair] != nil
        // Taking one's own request back, or ending a friendship, is not a "no" from the other.
        if let bond = bonds[pair], bond.status == .accepted || bond.requestedBy == me { asks[Ask(requester: me, asked: id)] = nil }
        endFriendship(pair)
        try finish()
        return existed
    }

    func block(_ id: SocialProfile.ID, on device: String) async throws {
        try await begin(.block)
        let me = try member(on: device)
        guard id != me else { throw SocialError.refused }
        guard profile(of: id) != nil else { throw SocialError.notFound }
        let block = Block(blocker: me, blocked: id)
        if blocks[block] == nil {
            try spend(.blocks, by: me)
            blocks[block] = stamp()
        }
        endFriendship(Pair(me, id))
        try finish()
    }

    func unblock(_ id: SocialProfile.ID, on device: String) async throws {
        try await begin(.unblock)
        let me = try writer(on: device)
        blocks[Block(blocker: me, blocked: id)] = nil
        try finish()
    }

    func blockedProfiles(on device: String) async throws -> [BlockedProfile] {
        try await begin(.blockedProfiles)
        let me = try user(on: device)
        return blocks.filter { $0.key.blocker == me }
            .sorted { ($1.value, $0.key.blocked.rawValue) < ($0.value, $1.key.blocked.rawValue) }
            .compactMap { block, date in
                profile(of: block.blocked).map { BlockedProfile(id: block.blocked, handle: $0.handle, displayName: $0.displayName, blockedAt: date) }
            }
    }

    func report(_ report: SocialReport, on device: String) async throws {
        try await begin(.report)
        let me = try writer(on: device)
        let reason = report.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...SocialReport.reasonLimit).contains(ServerText.length(reason)) else { throw SocialError.refused }
        let owner: SocialProfile.ID
        var picture: String?
        switch report.targetType {
        case .visit:
            guard let visit = visits[.init(report.targetID)], readable(visit, by: me) else { throw SocialError.notFound }
            owner = visit.userID
            picture = visit.photoPath
        case .profile:
            let id = SocialProfile.ID(report.targetID)
            guard profile(of: id) != nil else {
                // Said as if somebody were there: otherwise it would tell a
                // blocked person that the other hasn't left, but blocked them.
                try spend(.reports, by: me)
                return
            }
            owner = id
            picture = card(id)?.avatarPath
        case .note:
            // Only what someone else wrote to this user, also when it was taken back since.
            if let note = world.notes[.init(report.targetID)], note.reader == me, !isBlocked(me, note.author) {
                owner = note.author
            } else {
                owner = try removedLine(report, from: me)
            }
        case .reply:
            if let reply = world.replies[.init(report.targetID)], sees(reply, me) {
                owner = reply.sender
            } else {
                owner = try removedLine(report, from: me)
            }
        case .planLine:
            // Also when one of the two has blocked the other since.
            owner = try world.author(ofLine: .init(report.targetID), readBy: me) ?? removedLine(report, from: me)
        }
        guard owner != me else { throw SocialError.refused }
        // Every call counts, the same report again too.
        try spend(.reports, by: me)
        if !reports.contains(where: { $0.reporter == me && $0.type == report.targetType && $0.target == report.targetID }) {
            reports.append(ReportRow(reporter: me, type: report.targetType, target: report.targetID, owner: owner, picture: picture))
        }
        // Three different people hide a visit until the moderator looks.
        let reporters = Set(reports.filter { $0.type == .visit && $0.target == report.targetID }.compactMap(\.reporter))
        if report.targetType == .visit, reporters.count >= 3 {
            let id = SharedVisit.ID(report.targetID)
            if visits[id]?.hiddenAt == nil {
                let moment = stamp()
                visits[id]?.hiddenAt = moment
                visits[id]?.updatedAt = moment
            }
        }
        try finish()
    }

    private func removedLine(_ report: SocialReport, from me: SocialProfile.ID) throws -> SocialProfile.ID {
        let line = world.removed.last { $0.type == report.targetType && $0.id == report.targetID && $0.reader == me }
        guard let line else { throw SocialError.notFound }
        return line.author
    }

    // MARK: - The rules

    /// The server's clock: the scripted one, never behind the last write.
    var clock: Date { max(now, lastStamp) }

    func stamp() -> Date {
        lastStamp = max(now, lastStamp + 0.001)
        return lastStamp
    }

    private static func micros(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }

    /// Neither sees the other: one blocked the other, or one is suspended.
    func isBlocked(_ one: SocialProfile.ID, _ other: SocialProfile.ID) -> Bool {
        if one != other, suspended.contains(one) || suspended.contains(other) { return true }
        return blocks[Block(blocker: one, blocked: other)] != nil || blocks[Block(blocker: other, blocked: one)] != nil
    }

    /// The owner is the viewer, or they have an accepted friendship and
    /// neither blocked the other.
    func canSee(_ owner: SocialProfile.ID, viewer: SocialProfile.ID) -> Bool {
        owner == viewer || (bonds[Pair(owner, viewer)]?.status == .accepted && !isBlocked(owner, viewer))
    }

    func readable(_ visit: VisitRow, by viewer: SocialProfile.ID) -> Bool {
        visit.userID == viewer
            || (visit.hiddenAt == nil && visit.deletedAt == nil && visit.visibleAt <= clock && canSee(visit.userID, viewer: viewer)
                && (visit.audience == .friends || closeLists[visit.userID]?[viewer] != nil))
    }

    /// Accepted friends who can be seen, with when each friendship began.
    private func friends(of me: SocialProfile.ID) -> [SocialProfile.ID: Date] {
        var friends: [SocialProfile.ID: Date] = [:]
        for (pair, bond) in bonds where pair.has(me) && bond.status == .accepted {
            friends[pair.other(than: me)] = bond.acceptedAt ?? bond.createdAt
        }
        return friends
    }

    private func accepted(_ bond: Bond) -> Bond {
        var bond = bond
        bond.status = .accepted
        bond.acceptedAt = stamp()
        return bond
    }

    func shows(_ visit: SharedVisit.ID, reactionOf id: SocialProfile.ID) -> Bool { reactions[visit]?.keys.contains { $0.user == id } == true }

    /// Removes a friendship or a request, and with it the two people's paws on
    /// each other's visits.
    private func endFriendship(_ pair: Pair) {
        world.removeAll(between: pair.a, and: pair.b, at: clock)
        // Off each other's lists. Their phones drop everything of the other's,
        // so nothing is left to take back.
        for (one, other) in [(pair.a, pair.b), (pair.b, pair.a)] {
            closeLists[one]?[other] = nil
            takenBack[one] = takenBack[one]?.filter { visits[$0.key]?.userID != other }
        }
        guard bonds.removeValue(forKey: pair) != nil else { return }
        for visit in visits.values where pair.has(visit.userID) {
            let other = pair.other(than: visit.userID)
            guard let given = reactions[visit.id], given.keys.contains(where: { $0.user == other }) else { continue }
            reactions[visit.id] = given.filter { $0.key.user != other }
            touch(visit.id)
        }
    }

    /// A reaction coming or going moves the visit forward in everyone's sync.
    func touch(_ id: SharedVisit.ID) {
        guard visits[id] != nil else { return }
        visits[id]?.updatedAt = stamp()
    }

    func card(_ id: SocialProfile.ID) -> SocialProfile? {
        profile(of: id).map { SocialProfile(id: id, handle: $0.handle, displayName: $0.displayName, avatarPath: $0.avatarPath, about: $0.about) }
    }

    private func shared(_ visit: VisitRow, for viewer: SocialProfile.ID) -> SharedVisit {
        SharedVisit(
            id: visit.id, userID: visit.userID, placeID: visit.placeID ?? .init(""), visitedAt: visit.visitedAt, visibleAt: visit.visibleAt,
            note: visit.note, photoPath: visit.photoPath, thumbPath: visit.thumbPath,
            coordinate: visit.latitude.flatMap { latitude in visit.longitude.map { Coordinate(latitude: latitude, longitude: $0) } },
            placeLabel: visit.placeLabel, updatedAt: visit.updatedAt, isHidden: visit.hiddenAt != nil,
            audience: visit.userID == viewer ? visit.audience : nil, revision: visit.userID == viewer ? visit.revision : nil,
            reactions: (reactions[visit.id] ?? [:])
                .filter { $0.key.user == viewer || !isBlocked(viewer, $0.key.user) }
                .sorted { ($0.value, $0.key.user.rawValue) < ($1.value, $1.key.user.rawValue) }
                .map { Reaction(userID: $0.key.user, kind: $0.key.kind, createdAt: $0.value) }
        )
    }

    private static func isOwnPath(_ path: String, of user: SocialProfile.ID) -> Bool {
        let prefix = user.rawValue + "/"
        guard path.hasPrefix(prefix) else { return false }
        return path.dropFirst(prefix.count).wholeMatch(
            of: /([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-[A-Za-z0-9]{6,32}(-t)?|avatar-[A-Za-z0-9]{6,32})\.jpg/
        ) != nil
    }

    // The word list of `private.banned_words`, by kind.

    /// May not appear anywhere in a handle or a display name.
    static let reservedWords: Set<String> = [
        "admin", "administrator", "customercare", "daijin", "helpdesk", "helpline", "moderator", "official", "security", "staff",
        "support", "system", "verified",
    ]
    /// A handle may not be exactly this. Short words that sit inside ordinary names.
    static let exactWords: Set<String> = ["help", "mod", "mods", "owner", "root", "team"]
    /// May not appear anywhere in a handle, a display name, a note or a name
    /// the user typed for a place.
    static let blockedWords: Set<String> = ["idiot", "moron"]
    /// Ordinary words that happen to hold a reserved one, set aside before
    /// reserved words are looked for.
    static let allowedWords: Set<String> = ["badminton", "padmini"]

    enum Usage {
        case handle
        /// A display name.
        case name
        /// A note, or a name typed for a place.
        case text
    }

    /// `text` as the word list reads it: capitals lowered, the digits and
    /// signs that stand in for letters put back (0 o, 3 e, 4 a, 5 s, 7 t, 8 b,
    /// @ a, $ s, ! i, and 1 as `one`), and everything that is not a to z dropped.
    static func fold(_ text: String, one: Character) -> String {
        let swaps: [Character: Character] = ["0": "o", "1": one, "3": "e", "4": "a", "5": "s", "7": "t", "8": "b", "@": "a", "$": "s", "!": "i"]
        return String(text.unicodeScalars.compactMap { scalar -> Character? in
            let character = Character(scalar)
            if ("a"..."z").contains(character) { return character }
            if ("A"..."Z").contains(character) { return Character(character.lowercased()) }
            return swaps[character]
        })
    }

    /// Whether the server's word list refuses `text`: a reserved or blocked
    /// word anywhere in it, through digits, separators, capitals and letters
    /// that only look like it, or a word of the longer list by itself.
    static func hasBannedWord(_ text: String, _ usage: Usage) -> Bool {
        let text = plain(text)
        if hasWholeWord(text) { return true }
        return [Character("i"), Character("l")].contains { one in
            let folded = fold(text, one: one)
            if blockedWords.contains(where: { folded.contains($0) }) { return true }
            if usage == .handle, exactWords.contains(folded) { return true }
            guard usage != .text else { return false }
            let spare = allowedWords.sorted { ($1.count, $0) < ($0.count, $1) }.reduce(folded) { $0.replacing($1, with: " ") }
            return reservedWords.contains { spare.contains($0) }
        }
    }

    // MARK: - The pretend people

    /// A newcomer finds the cast already there: friends, and a request each way.
    private func meetCast(_ id: SocialProfile.ID) {
        for person in cast {
            let other = Self.userID(for: person.token)
            switch person.tie {
            case .friend:
                let moment = stamp()
                bonds[Pair(id, other)] = Bond(requestedBy: other, status: .accepted, createdAt: moment, acceptedAt: moment)
            case .askedYou:
                bonds[Pair(id, other)] = Bond(requestedBy: other, status: .pending, createdAt: stamp(), acceptedAt: nil)
            case .youAsked:
                bonds[Pair(id, other)] = Bond(requestedBy: id, status: .pending, createdAt: stamp(), acceptedAt: nil)
            case .stranger:
                break
            }
        }
    }

    /// How long every answer takes from now on.
    public func setDelay(_ delay: Duration) { self.delay = delay }

    /// One more visit of a pretend friend, shared as it happened: for what has
    /// to fall on a day of the sample journal's.
    public func addSampleVisit(of handle: String, at spot: Place, on visitedAt: Date, note: String, photo: String) {
        let author = Self.userID(for: "scripted.\(handle)")
        guard castIDs.contains(author) else { return }
        let id = SharedVisit.ID(SocialPaths.uuid(named: "scripted.extra.\(handle).\(spot.id.rawValue).\(note)"))
        guard visits[id] == nil else { return }
        let placeID: SharedPlace.ID
        if let known = places.first(where: { $0.createdBy == author && $0.reference.name == spot.name }) {
            placeID = known.id
        } else {
            placeID = .init(SocialPaths.uuid(named: "place.extra.\(spot.id.rawValue)"))
            places.append(PlaceRow(id: placeID, reference: PlaceReference(spot), createdBy: author, createdAt: visitedAt))
        }
        let picture = "\(Moment.samplePrefix)\(photo).jpg"
        visits[id] = VisitRow(
            id: id, userID: author, placeID: placeID, visitedAt: visitedAt, note: note, photoPath: picture, thumbPath: picture,
            createdAt: visitedAt, photoChangedAt: visitedAt, visibleAt: visitedAt + Self.visibilityDelay,
            updatedAt: visitedAt + 60, deletedAt: nil, hiddenAt: nil
        )
    }

    /// One of the cast wants to go where `visit` was, since `date`.
    public func addSampleWish(of handle: String, on visit: SharedVisit.ID, at date: Date) {
        let author = Self.userID(for: "scripted.\(handle)")
        guard castIDs.contains(author), visits[visit] != nil else { return }
        reactions[visit, default: [:]][Given(user: author, kind: .want)] = date
    }

    struct SamplePerson: Sendable {
        enum Tie: Sendable {
            case friend, askedYou, youAsked, stranger
        }

        var handle: String
        var name: String
        var tie: Tie
        /// A picture the app ships, for the few who have one.
        var picture: String?
        var about = ""

        /// Signing in with this identity token signs in as them.
        var token: String { "scripted.\(handle)" }
    }

    struct SampleVisit: Sendable {
        var handle: String
        /// One of `DemoJournal.spots`, which is where the sample journal's
        /// own visits are, so "you've both been here" has something to show.
        var spot: String
        var hoursAgo: Double
        var note: String
        var photo: String
        /// At a starter place of the same kind when a catalogue was given.
        var fromCatalogue = false
    }

    static let samplePeople: [SamplePerson] = [
        .init(handle: "asha", name: "Asha Raman", tie: .friend, picture: "chai", about: "Filter coffee, then everything else"),
        .init(handle: "kabir", name: "Kabir Menon", tie: .friend),
        .init(handle: "meera_eats", name: "Meera Iyer", tie: .friend, picture: "thali", about: "Will travel for a good thali"),
        .init(handle: "rohan_k", name: "Rohan Kapoor", tie: .askedYou),
        .init(handle: "tara", name: "Tara Joseph", tie: .youAsked),
        .init(handle: "nikhil", name: "Nikhil Das", tie: .stranger),
        .init(handle: "zoya", name: "Zoya Khan", tie: .stranger),
    ]

    /// Twenty-three visits, with every sample picture. One is an hour old, so it is
    /// not yet anyone's to see; one belongs to someone who is not yet a friend.
    /// New ones go to the end: a visit is named after its number.
    static let sampleVisits: [SampleVisit] = [
        .init(handle: "asha", spot: "poonga", hoursAgo: 1, note: "Cappuccino", photo: "cappuccino"),
        .init(handle: "asha", spot: "kaapi", hoursAgo: 5, note: "Filter coffee", photo: "filter-coffee"),
        .init(handle: "asha", spot: "bakehouse", hoursAgo: 28, note: "Almond croissant", photo: "croissant", fromCatalogue: true),
        .init(handle: "asha", spot: "thinnai", hoursAgo: 74, note: "Masala dosa", photo: "masala-dosa", fromCatalogue: true),
        .init(handle: "asha", spot: "sakkarai", hoursAgo: 9 * 24, note: "Mango ice cream", photo: "ice-cream"),
        .init(handle: "kabir", spot: "biryani", hoursAgo: 26, note: "Chicken biryani", photo: "biryani"),
        .init(handle: "kabir", spot: "pizzeria", hoursAgo: 4 * 24, note: "Margherita", photo: "pizza", fromCatalogue: true),
        .init(handle: "kabir", spot: "brew", hoursAgo: 6 * 24 + 3, note: "Wheat beer", photo: "craft-beer"),
        .init(handle: "kabir", spot: "burger", hoursAgo: 11 * 24, note: "Smash burger", photo: "burger", fromCatalogue: true),
        .init(handle: "meera_eats", spot: "thinnai", hoursAgo: 2 * 24 + 4, note: "Mini meals", photo: "thali"),
        .init(handle: "meera_eats", spot: "poonga", hoursAgo: 7 * 24, note: "Pasta", photo: "pasta", fromCatalogue: true),
        .init(handle: "meera_eats", spot: "park-cafe", hoursAgo: 15 * 24, note: "Chai", photo: "chai", fromCatalogue: true),
        .init(handle: "meera_eats", spot: "cake", hoursAgo: 20 * 24, note: "Banana cake", photo: "cake"),
        .init(handle: "rohan_k", spot: "kaapi", hoursAgo: 30, note: "Idli", photo: "idli"),
        // At Kabir's table.
        .init(handle: "meera_eats", spot: "biryani", hoursAgo: 26.5, note: "Mutton biryani", photo: "biryani"),
        // At the sample person's own table: the evening "a friend paid".
        .init(handle: "asha", spot: "poonga", hoursAgo: 387, note: "Cappuccino", photo: "cappuccino"),
        // Again where both go.
        .init(handle: "asha", spot: "kaapi", hoursAgo: 8 * 24 + 2, note: "Idli", photo: "idli"),
        // Four days in Goa, and Kabir's weekend in Pondicherry.
        .init(handle: "asha", spot: "anjuna", hoursAgo: 44 * 24, note: "Sourdough", photo: "croissant"),
        .init(handle: "asha", spot: "fontainhas", hoursAgo: 43 * 24 - 3, note: "Cappuccino", photo: "cappuccino"),
        .init(handle: "asha", spot: "shack", hoursAgo: 42 * 24, note: "Fish thali", photo: "thali"),
        .init(handle: "asha", spot: "shack", hoursAgo: 41 * 24 + 2, note: "Ice cream by the sea", photo: "ice-cream"),
        .init(handle: "kabir", spot: "creperie", hoursAgo: 30 * 24, note: "Crêpe", photo: "pizza"),
        .init(handle: "kabir", spot: "creperie", hoursAgo: 29 * 24 + 4, note: "Banana cake", photo: "cake"),
    ]

    private struct World {
        var people: [SocialProfile.ID: Profile?] = [:]
        var places: [PlaceRow] = []
        var visits: [SharedVisit.ID: VisitRow] = [:]
        var reactions: [SharedVisit.ID: [Given: Date]] = [:]
    }

    /// The same people, places and visits for the same date and catalogue.
    private static func sampleWorld(now: Date, catalogue: SeedCatalogue, places: [PlaceRow]) -> World {
        var world = World()
        world.places = places
        for person in samplePeople {
            world.people[userID(for: person.token)] = Profile(
                handle: person.handle, displayName: person.name, avatarPath: person.picture.map { "\(Moment.samplePrefix)\($0).jpg" }, createdAt: now - 90 * 86_400,
                about: person.about
            )
        }
        // The best-known starter places of each kind, taken in turn.
        let starters = Dictionary(grouping: catalogue.places.sorted { ($1.score, $0.id) < ($0.score, $1.id) }, by: \.category)
        var taken: [PlaceCategory: Int] = [:]

        for (index, sample) in sampleVisits.enumerated() {
            guard let spot = DemoJournal.spots.first(where: { $0.key == sample.spot }) else { continue }
            let author = userID(for: "scripted.\(sample.handle)")
            var reference = PlaceReference(
                provider: .manual, providerPlaceID: nil, name: spot.name, coordinate: Coordinate(latitude: spot.latitude, longitude: spot.longitude),
                city: City.containing(Coordinate(latitude: spot.latitude, longitude: spot.longitude))?.rawValue, category: spot.category.rawValue
            )
            if sample.fromCatalogue, let choices = starters[spot.category] ?? starters[.restaurant], !choices.isEmpty {
                let seed = choices[taken[spot.category, default: 0] % choices.count]
                taken[spot.category, default: 0] += 1
                reference = Self.reference(seed)
            }
            let placeID: SharedPlace.ID
            if let known = world.places.first(where: {
                $0.reference.provider == reference.provider && $0.reference.providerPlaceID == reference.providerPlaceID
                    && $0.reference.name == reference.name && (reference.provider != .manual || $0.createdBy == author)
            }) {
                placeID = known.id
            } else {
                placeID = .init(SocialPaths.uuid(named: "place.\(world.places.count)"))
                world.places.append(PlaceRow(id: placeID, reference: reference, createdBy: author, createdAt: now - sample.hoursAgo * 3600))
            }
            let visitedAt = now - sample.hoursAgo * 3600
            let id = SharedVisit.ID(SocialPaths.uuid(named: "scripted.visit.\(index)"))
            let picture = "\(Moment.samplePrefix)\(sample.photo).jpg"
            world.visits[id] = VisitRow(
                id: id, userID: author, placeID: placeID, visitedAt: visitedAt, note: sample.note, photoPath: picture, thumbPath: picture,
                // It reached the server as it happened, so its two hours count from then.
                createdAt: visitedAt, photoChangedAt: visitedAt, visibleAt: visitedAt + visibilityDelay,
                // Sent a minute after the photo was kept.
                updatedAt: visitedAt + 60, deletedAt: nil, hiddenAt: nil
            )
        }
        // Friends of friends give each other paws too.
        func visit(_ number: Int) -> SharedVisit.ID { .init(SocialPaths.uuid(named: "scripted.visit.\(number)")) }
        world.reactions[visit(1)] = [Given(user: userID(for: "scripted.kabir")): now - 4 * 3600]
        world.reactions[visit(5)] = [
            Given(user: userID(for: "scripted.meera_eats")): now - 20 * 3600, Given(user: userID(for: "scripted.asha")): now - 19 * 3600,
        ]
        return world
    }
}

// MARK: - The protocol, as the phone named `thisPhone`

extension ScriptedSocial {
    public func session() async throws -> SocialSession? { session(on: Self.thisPhone) }
    public func signIn(with credential: AppleCredential) async throws -> SocialSession { try await signIn(with: credential, on: Self.thisPhone) }
    public func signOut() async throws { try await signOut(on: Self.thisPhone) }
    public func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile { try await saveProfile(draft, on: Self.thisPhone) }
    public func handleStatus(_ handle: String) async throws -> HandleStatus { try await handleStatus(handle, on: Self.thisPhone) }
    public func setAvatar(_ path: String?) async throws -> SocialProfile { try await setAvatar(path, on: Self.thisPhone) }
    public func setFindable(_ isFindable: Bool) async throws { try await setFindable(isFindable, on: Self.thisPhone) }
    public func agree(_ version: Int) async throws { try await agree(version, on: Self.thisPhone) }
    public func exportMe() async throws -> Data { try await exportMe(on: Self.thisPhone) }
    @discardableResult
    public func deleteAccount() async throws -> AppleOutcome { try await deleteAccount(on: Self.thisPhone) }
    public func push(_ change: SocialChange) async throws { try await push(change, on: Self.thisPhone) }
    public func save(_ visit: VisitUpload, revision: Int?, again: Bool) async throws -> Int? {
        try await save(visit, revision: revision, again: again, on: Self.thisPhone)
    }
    public func uploadPhoto(from file: URL, to path: String) async throws { try await uploadPhoto(from: file, to: path, on: Self.thisPhone) }
    public func removePhotos(at paths: [String]) async throws { try await removePhotos(at: paths, on: Self.thisPhone) }
    public func registerPushToken(_ registration: PushRegistration) async throws { try await registerPushToken(registration, on: Self.thisPhone) }
    public func removePushToken(deviceID: String) async throws { try await removePushToken(deviceID: deviceID, on: Self.thisPhone) }
    public func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool) async throws { try await setCloseFriend(id, isClose, on: Self.thisPhone) }
    public func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?) async throws {
        try await savePushChoices(choices, silent: silent, on: Self.thisPhone)
    }
    public func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
        try await changes(after: cursor, limit: limit, on: Self.thisPhone)
    }
    public func fetchPhoto(at path: String, to file: URL) async throws { try await fetchPhoto(at: path, to: file, on: Self.thisPhone) }
    public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
        try await findProfiles(handlePrefix: handlePrefix, on: Self.thisPhone)
    }
    public func invitedProfile(handle: String) async throws -> SocialProfile? { try await invitedProfile(handle: handle, on: Self.thisPhone) }
    public func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status { try await requestFriend(id, on: Self.thisPhone) }
    public func acceptFriend(_ id: SocialProfile.ID) async throws { try await acceptFriend(id, on: Self.thisPhone) }
    @discardableResult
    public func removeFriend(_ id: SocialProfile.ID) async throws -> Bool { try await removeFriend(id, on: Self.thisPhone) }
    public func block(_ id: SocialProfile.ID) async throws { try await block(id, on: Self.thisPhone) }
    public func unblock(_ id: SocialProfile.ID) async throws { try await unblock(id, on: Self.thisPhone) }
    public func blockedProfiles() async throws -> [BlockedProfile] { try await blockedProfiles(on: Self.thisPhone) }
    public func report(_ report: SocialReport) async throws { try await self.report(report, on: Self.thisPhone) }
    public func together() async throws -> Together { try await together(on: Self.thisPhone) }
    public func send(_ change: TogetherChange) async throws { try await send(change, on: Self.thisPhone) }
    public func openNote(_ id: LeftNote.ID) async throws -> String { try await openNote(id, on: Self.thisPhone) }
}

extension ScriptedSocial {
    /// One pretend device with its own session on a shared pretend server.
    public struct Phone: SocialBackend {
        let server: ScriptedSocial
        public let name: String

        public func session() async throws -> SocialSession? { await server.session(on: name) }
        public func signIn(with credential: AppleCredential) async throws -> SocialSession { try await server.signIn(with: credential, on: name) }
        public func signOut() async throws { try await server.signOut(on: name) }
        public func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile { try await server.saveProfile(draft, on: name) }
        public func handleStatus(_ handle: String) async throws -> HandleStatus { try await server.handleStatus(handle, on: name) }
        public func setAvatar(_ path: String?) async throws -> SocialProfile { try await server.setAvatar(path, on: name) }
        public func setFindable(_ isFindable: Bool) async throws { try await server.setFindable(isFindable, on: name) }
        public func agree(_ version: Int) async throws { try await server.agree(version, on: name) }
        public func exportMe() async throws -> Data { try await server.exportMe(on: name) }
        @discardableResult
        public func deleteAccount() async throws -> AppleOutcome { try await server.deleteAccount(on: name) }
        public func push(_ change: SocialChange) async throws { try await server.push(change, on: name) }
        public func save(_ visit: VisitUpload, revision: Int?, again: Bool) async throws -> Int? {
            try await server.save(visit, revision: revision, again: again, on: name)
        }
        public func uploadPhoto(from file: URL, to path: String) async throws { try await server.uploadPhoto(from: file, to: path, on: name) }
        public func removePhotos(at paths: [String]) async throws { try await server.removePhotos(at: paths, on: name) }
        public func registerPushToken(_ registration: PushRegistration) async throws { try await server.registerPushToken(registration, on: name) }
        public func removePushToken(deviceID: String) async throws { try await server.removePushToken(deviceID: deviceID, on: name) }
        public func setCloseFriend(_ id: SocialProfile.ID, _ isClose: Bool) async throws { try await server.setCloseFriend(id, isClose, on: name) }
        public func savePushChoices(_ choices: PushChoices, silent: [SocialProfile.ID]?) async throws {
            try await server.savePushChoices(choices, silent: silent, on: name)
        }
        public func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
            try await server.changes(after: cursor, limit: limit, on: name)
        }
        public func fetchPhoto(at path: String, to file: URL) async throws { try await server.fetchPhoto(at: path, to: file, on: name) }
        public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
            try await server.findProfiles(handlePrefix: handlePrefix, on: name)
        }
        public func invitedProfile(handle: String) async throws -> SocialProfile? { try await server.invitedProfile(handle: handle, on: name) }
        public func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status { try await server.requestFriend(id, on: name) }
        public func acceptFriend(_ id: SocialProfile.ID) async throws { try await server.acceptFriend(id, on: name) }
        @discardableResult
        public func removeFriend(_ id: SocialProfile.ID) async throws -> Bool { try await server.removeFriend(id, on: name) }
        public func block(_ id: SocialProfile.ID) async throws { try await server.block(id, on: name) }
        public func unblock(_ id: SocialProfile.ID) async throws { try await server.unblock(id, on: name) }
        public func blockedProfiles() async throws -> [BlockedProfile] { try await server.blockedProfiles(on: name) }
        public func report(_ report: SocialReport) async throws { try await server.report(report, on: name) }
        public func together() async throws -> Together { try await server.together(on: name) }
        public func send(_ change: TogetherChange) async throws { try await server.send(change, on: name) }
        public func openNote(_ id: LeftNote.ID) async throws -> String { try await server.openNote(id, on: name) }
    }
}

extension AppleCredential {
    /// A made-up credential for `ScriptedSocial`: the same name is always the
    /// same person, and a pretend friend's handle signs in as them.
    public static func scripted(_ name: String) -> AppleCredential {
        AppleCredential(identityToken: "scripted.\(name)", nonce: "scripted-nonce")
    }
}
