import Foundation

/// A pretend server that lives in memory and never opens a connection. Tests
/// use it, and so does the sample ledger, which is why release builds have it.
///
/// It keeps the server's rules, so a screen that works against it works
/// against the real one: a visit reaches friends two hours after it started,
/// a pending request gives nothing, friendships are mutual, a block hides both
/// people from each other, and nothing is read without a session.
///
/// One instance is one server. `phone(_:)` gives each pretend device its own
/// session; the actor itself answers as the phone named `thisPhone`.
public actor ScriptedSocial: SocialBackend {
    /// What was asked of the server, without anything that was said.
    public enum Call: Hashable, Sendable {
        case signIn, signOut, saveProfile, deleteAccount
        case push(SharedVisit.ID)
        case upload(String)
        case removePhotos
        case registerPushToken
        case changes
        case fetch(String)
        case findProfiles, requestFriend, acceptFriend, removeFriend, block, unblock, blockedProfiles, report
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

    public static let thisPhone = "this-phone"
    /// As on the server: friends see a visit this long after it started.
    public static let visibilityDelay: TimeInterval = 2 * 3600

    // MARK: - State

    private struct Profile {
        var handle: String
        var displayName: String
        var avatarPath: String?
    }

    private struct Pair: Hashable {
        var a: SocialProfile.ID
        var b: SocialProfile.ID

        init(_ one: SocialProfile.ID, _ other: SocialProfile.ID) {
            a = min(one.rawValue, other.rawValue) == one.rawValue ? one : other
            b = a == one ? other : one
        }

        func has(_ id: SocialProfile.ID) -> Bool { a == id || b == id }
        func other(than id: SocialProfile.ID) -> SocialProfile.ID { a == id ? b : a }
    }

    private struct Bond {
        var requestedBy: SocialProfile.ID
        var status: Friendship.Status
        var createdAt: Date
        var acceptedAt: Date?
    }

    private struct Block: Hashable {
        var blocker: SocialProfile.ID
        var blocked: SocialProfile.ID
    }

    private struct PlaceRow {
        var id: SharedPlace.ID
        var reference: PlaceReference
        var createdBy: SocialProfile.ID?
    }

    private struct VisitRow {
        var id: SharedVisit.ID
        var userID: SocialProfile.ID
        var placeID: SharedPlace.ID
        var visitedAt: Date
        var note: String?
        var photoPath: String?
        var thumbPath: String?
        var updatedAt: Date
        var deletedAt: Date?
        var hiddenAt: Date?

        var visibleAt: Date { visitedAt + ScriptedSocial.visibilityDelay }
    }

    private struct ReportKey: Hashable {
        var reporter: SocialProfile.ID
        var type: SocialReport.TargetType
        var target: String
    }

    /// Everyone who ever signed in, with a profile or not yet.
    private var people: [SocialProfile.ID: Profile?] = [:]
    private var bonds: [Pair: Bond] = [:]
    private var blocks: [Block: Date] = [:]
    private var places: [PlaceRow] = []
    private var visits: [SharedVisit.ID: VisitRow] = [:]
    private var reactions: [SharedVisit.ID: [SocialProfile.ID: Date]] = [:]
    private var reports: Set<ReportKey> = []
    private var files: [String: Data] = [:]
    private var pushTokens: [String: PushRegistration] = [:]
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
    private let delay: Duration

    public private(set) var calls: [Call] = []
    private var isOffline = false
    private var refusals: (count: Int, error: SocialError) = (0, .refused)
    private var lostReplies = 0
    private var rule: (@Sendable (Call, Int) -> SocialError?)?

    /// - Parameters:
    ///   - now: The server's clock. It moves only when told to, so the same
    ///     date always gives the same pretend friends and visits.
    ///   - catalogue: Where most of the pretend friends' visits are. Without
    ///     one they are all at invented places.
    public init(
        now: Date, catalogue: SeedCatalogue = .empty, cast: Cast = .sample, settle: TimeInterval = 0, delay: Duration = .zero
    ) {
        self.now = now
        self.settle = settle
        self.delay = delay
        lastStamp = now
        switch cast {
        case .none:
            self.cast = []
        case .sample:
            self.cast = Self.samplePeople
            let world = Self.sampleWorld(now: now, catalogue: catalogue)
            people = world.people
            castIDs = Set(world.people.keys)
            places = world.places
            visits = world.visits
            reactions = world.reactions
        }
    }

    public func setNow(_ date: Date) { now = date }
    public func advance(by interval: TimeInterval) { now += interval }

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

    public func storedPaths() -> [String] { files.keys.sorted() }

    // MARK: - Session

    private func begin(_ call: Call) async throws {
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
    private func finish() throws {
        guard lostReplies > 0 else { return }
        lostReplies -= 1
        throw SocialError.offline
    }

    private func user(on device: String) throws -> SocialProfile.ID {
        guard let id = sessions[device], people[id] != nil else { throw SocialError.signedOut }
        return id
    }

    private func profile(of id: SocialProfile.ID) -> Profile? { people[id] ?? nil }

    /// A session and a profile, which every write but the profile itself needs.
    private func member(on device: String) throws -> SocialProfile.ID {
        let id = try user(on: device)
        guard profile(of: id) != nil else { throw SocialError.refused }
        return id
    }

    func session(on device: String) -> SocialSession? {
        guard let id = sessions[device], people[id] != nil else { return nil }
        let profile = profile(of: id)
        return SocialSession(userID: id, handle: profile?.handle, displayName: profile?.displayName)
    }

    func signIn(with credential: AppleCredential, on device: String) async throws -> SocialSession {
        try await begin(.signIn)
        guard !credential.identityToken.isEmpty, !credential.nonce.isEmpty else { throw SocialError.refused }
        let id = Self.userID(for: credential.identityToken)
        if people[id] == nil { people[id] = .some(nil) }
        sessions[device] = id
        try finish()
        let profile = profile(of: id)
        return SocialSession(userID: id, handle: profile?.handle, displayName: profile?.displayName)
    }

    /// The phone forgets its session whether or not the server heard.
    func signOut(on device: String) async throws {
        defer { sessions[device] = nil }
        try await begin(.signOut)
    }

    func saveProfile(_ draft: ProfileDraft, on device: String) async throws -> SocialProfile {
        try await begin(.saveProfile)
        let id = try user(on: device)
        let handle = draft.handle.lowercased()
        guard handle.wholeMatch(of: /[a-z0-9_]{3,20}/) != nil, !Self.hasBannedWord(handle, inHandle: true) else { throw SocialError.refused }
        let name = draft.displayName
        guard (1...40).contains(name.count), name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              !Self.hasBannedWord(name, inHandle: false) else { throw SocialError.refused }
        guard !people.contains(where: { $0.key != id && $0.value?.handle == handle }) else { throw SocialError.conflict }
        let isNew = profile(of: id) == nil
        people[id] = Profile(handle: handle, displayName: name, avatarPath: profile(of: id)?.avatarPath)
        if isNew, !castIDs.contains(id) { meetCast(id) }
        try finish()
        return SocialProfile(id: id, handle: handle, displayName: name, avatarPath: profile(of: id)?.avatarPath)
    }

    func deleteAccount(on device: String) async throws {
        try await begin(.deleteAccount)
        let id = try user(on: device)
        for pair in bonds.keys where pair.has(id) { endFriendship(pair) }
        blocks = blocks.filter { $0.key.blocker != id && $0.key.blocked != id }
        for visit in visits.values where visit.userID == id {
            visits[visit.id] = nil
            reactions[visit.id] = nil
        }
        for (visitID, given) in reactions where given[id] != nil {
            reactions[visitID]?[id] = nil
            touch(visitID)
        }
        files = files.filter { !$0.key.hasPrefix(id.rawValue + "/") }
        pushTokens = pushTokens.filter { !$0.key.hasPrefix(id.rawValue + "/") }
        // A manual place stays for whoever else visited it, owned by no one.
        for index in places.indices where places[index].createdBy == id { places[index].createdBy = nil }
        people[id] = nil
        sessions = sessions.filter { $0.value != id }
        try finish()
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

    private func write(_ upload: VisitUpload, by me: SocialProfile.ID) throws {
        guard SocialPaths.isLowercaseUUID(upload.id.rawValue) else { throw SocialError.refused }
        let existing = visits[upload.id]
        if let existing, existing.userID != me { throw SocialError.refused }
        if upload.isDeleted {
            // A tombstone for a visit that never arrived has nothing to do.
            guard var row = existing else { return }
            let moment = stamp()
            row.deletedAt = row.deletedAt ?? moment
            row.note = nil
            row.updatedAt = moment
            visits[row.id] = row
            return
        }
        // Past visits only, with five minutes for a phone whose clock runs fast.
        guard upload.visitedAt <= clock + 300 else { throw SocialError.refused }
        let note = upload.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard note.count <= VisitUpload.noteLimit, !Self.hasBannedWord(note, inHandle: false) else { throw SocialError.refused }
        guard SocialPaths.isPhotoPath(upload.photoPath, user: me, visit: upload.id, thumb: false),
              SocialPaths.isPhotoPath(upload.thumbPath, user: me, visit: upload.id, thumb: true) else { throw SocialError.refused }
        let placeID = try place(for: upload.place, by: me)
        visits[upload.id] = VisitRow(
            id: upload.id, userID: me, placeID: placeID, visitedAt: upload.visitedAt, note: note.isEmpty ? nil : note,
            photoPath: upload.photoPath, thumbPath: upload.thumbPath, updatedAt: stamp(), deletedAt: nil, hiddenAt: existing?.hiddenAt
        )
    }

    /// The place a reference means: one row per starter or Apple place, first
    /// writer wins; a manual place is the same one only for the same person,
    /// name and spot.
    private func place(for reference: PlaceReference, by me: SocialProfile.ID) throws -> SharedPlace.ID {
        var reference = reference
        reference.name = reference.name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...PlaceReference.nameLimit).contains(reference.name.count), !Self.hasBannedWord(reference.name, inHandle: false),
              (-90...90).contains(reference.latitude), (-180...180).contains(reference.longitude) else { throw SocialError.refused }
        if reference.provider == .manual {
            guard reference.providerPlaceID == nil else { throw SocialError.refused }
            if let known = places.first(where: {
                $0.reference.provider == .manual && $0.createdBy == me && $0.reference.name.lowercased() == reference.name.lowercased()
                    && $0.reference.coordinate.distance(to: reference.coordinate) <= 75
            }) { return known.id }
        } else {
            guard let providerID = reference.providerPlaceID, !providerID.trimmingCharacters(in: .whitespaces).isEmpty else { throw SocialError.refused }
            if let known = places.first(where: { $0.reference.provider == reference.provider && $0.reference.providerPlaceID == providerID }) {
                return known.id
            }
        }
        let id = SharedPlace.ID(SocialPaths.uuid(named: "place.\(places.count)"))
        places.append(PlaceRow(id: id, reference: reference, createdBy: me))
        return id
    }

    private func react(_ change: ReactionChange, by me: SocialProfile.ID) throws {
        if change.isRemoved {
            guard reactions[change.visitID]?[me] != nil else { return }
            reactions[change.visitID]?[me] = nil
            touch(change.visitID)
            return
        }
        guard let visit = visits[change.visitID], visit.deletedAt == nil, visit.hiddenAt == nil, readable(visit, by: me) else {
            throw SocialError.notFound
        }
        guard reactions[visit.id]?[me] == nil else { return }
        reactions[visit.id, default: [:]][me] = stamp()
        touch(visit.id)
    }

    func uploadPhoto(from file: URL, to path: String, on device: String) async throws {
        try await begin(.upload(path))
        let me = try user(on: device)
        guard Self.isOwnPath(path, of: me) else { throw SocialError.refused }
        guard let data = try? Data(contentsOf: file) else { throw SocialError.notFound }
        guard !data.isEmpty, data.count <= SocialPaths.photoByteLimit else { throw SocialError.refused }
        guard files[path] == nil else { throw SocialError.conflict }
        files[path] = data
        try finish()
    }

    func removePhotos(at paths: [String], on device: String) async throws {
        try await begin(.removePhotos)
        let me = try user(on: device)
        guard paths.allSatisfy({ $0.hasPrefix(me.rawValue + "/") }) else { throw SocialError.refused }
        for path in paths { files[path] = nil }
        try finish()
    }

    func registerPushToken(_ registration: PushRegistration, on device: String) async throws {
        try await begin(.registerPushToken)
        let me = try user(on: device)
        guard registration.deviceID.wholeMatch(of: /[A-Za-z0-9-]{8,64}/) != nil,
              registration.token.wholeMatch(of: /[0-9a-f]{64,200}/) != nil else { throw SocialError.refused }
        pushTokens["\(me.rawValue)/\(registration.deviceID)"] = registration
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
            } else if let since = friends[visit.userID] {
                if readable(visit, by: me) {
                    // Never behind the cursor when it turns visible, or when we became friends.
                    feed.append((Self.micros(max(visit.updatedAt, visit.visibleAt, since)), visit.id, false))
                } else if let gone = visit.deletedAt ?? visit.hiddenAt, visit.visibleAt <= gone, Self.micros(visit.updatedAt) >= after.at {
                    // Deleted or hidden after friends could see it.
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

        var seen: Set<SocialProfile.ID> = [me]
        seen.formUnion(bonds.keys.filter { $0.has(me) }.map { $0.other(than: me) })
        seen.formUnion(live.map(\.userID))
        let rows = live.map { shared($0, for: me) }
        seen.formUnion(rows.flatMap { $0.reactions.map(\.userID) })

        return SocialChanges(
            visits: rows,
            tombstones: page.filter(\.gone).map { .init(id: $0.id) },
            places: places.filter { place in live.contains { $0.placeID == place.id } }
                .sorted { $0.id.rawValue < $1.id.rawValue }
                .map { SharedPlace(id: $0.id, reference: $0.reference) },
            profiles: seen.sorted { $0.rawValue < $1.rawValue }.compactMap { id in id == me || !isBlocked(me, id) ? card(id) : nil },
            friendships: bonds.filter { $0.key.has(me) }
                .sorted { ($0.value.createdAt, $0.key.a.rawValue, $0.key.b.rawValue) < ($1.value.createdAt, $1.key.a.rawValue, $1.key.b.rawValue) }
                .map { pair, bond in
                    Friendship(
                        userID: pair.other(than: me), status: bond.status, isRequestedByMe: bond.requestedBy == me, createdAt: bond.createdAt,
                        acceptedAt: bond.acceptedAt
                    )
                },
            nextCursor: page.last.map { SocialCursor(at: String($0.at), id: $0.id.rawValue) } ?? cursor,
            hasMore: page.count == size,
            serverTime: clock
        )
    }

    func fetchPhoto(at path: String, to file: URL, on device: String) async throws {
        try await begin(.fetch(path))
        let me = try user(on: device)
        guard let data = files[path] else { throw SocialError.notFound }
        let folder = String(path.prefix { $0 != "/" })
        let isShown = visits.values.contains {
            ($0.photoPath == path || $0.thumbPath == path) && $0.userID.rawValue == folder && readable($0, by: me)
        }
        guard folder == me.rawValue || isShown else { throw SocialError.notFound }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            throw SocialError.refused
        }
    }

    // MARK: - People

    func findProfiles(handlePrefix: String, on device: String) async throws -> [SocialProfile] {
        try await begin(.findProfiles)
        let me = try user(on: device)
        let wanted = handlePrefix.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        guard wanted.count >= 2 else { return [] }
        return people.keys
            .filter { $0 != me && !isBlocked(me, $0) }
            .compactMap(card)
            .filter { $0.handle.hasPrefix(wanted) }
            .sorted { ($0.handle != wanted ? 1 : 0, $0.handle) < ($1.handle != wanted ? 1 : 0, $1.handle) }
            .prefix(20)
            .map(\.self)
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
            bonds[pair] = Bond(requestedBy: me, status: .pending, createdAt: stamp(), acceptedAt: nil)
            status = .pending
        }
        try finish()
        return status
    }

    func acceptFriend(_ id: SocialProfile.ID, on device: String) async throws {
        try await begin(.acceptFriend)
        let me = try user(on: device)
        let pair = Pair(me, id)
        // Only the person who was asked can accept.
        guard let bond = bonds[pair], bond.status == .pending, bond.requestedBy == id else { throw SocialError.notFound }
        bonds[pair] = accepted(bond)
        try finish()
    }

    func removeFriend(_ id: SocialProfile.ID, on device: String) async throws -> Bool {
        try await begin(.removeFriend)
        let me = try user(on: device)
        let pair = Pair(me, id)
        let existed = bonds[pair] != nil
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
        if blocks[block] == nil { blocks[block] = stamp() }
        endFriendship(Pair(me, id))
        try finish()
    }

    func unblock(_ id: SocialProfile.ID, on device: String) async throws {
        try await begin(.unblock)
        let me = try user(on: device)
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
        let me = try user(on: device)
        let reason = report.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...SocialReport.reasonLimit).contains(reason.count) else { throw SocialError.refused }
        let owner: SocialProfile.ID
        switch report.targetType {
        case .visit:
            guard let visit = visits[.init(report.targetID)], readable(visit, by: me) else { throw SocialError.notFound }
            owner = visit.userID
        case .profile:
            let id = SocialProfile.ID(report.targetID)
            guard profile(of: id) != nil, !isBlocked(me, id) else { throw SocialError.notFound }
            owner = id
        }
        guard owner != me else { throw SocialError.refused }
        reports.insert(ReportKey(reporter: me, type: report.targetType, target: report.targetID))
        // Three different people hide a visit until the moderator looks.
        if report.targetType == .visit, reports.filter({ $0.type == .visit && $0.target == report.targetID }).count >= 3 {
            let id = SharedVisit.ID(report.targetID)
            if visits[id]?.hiddenAt == nil {
                let moment = stamp()
                visits[id]?.hiddenAt = moment
                visits[id]?.updatedAt = moment
            }
        }
        try finish()
    }

    // MARK: - The rules

    /// The server's clock: the scripted one, never behind the last write.
    private var clock: Date { max(now, lastStamp) }

    private func stamp() -> Date {
        lastStamp = max(now, lastStamp + 0.001)
        return lastStamp
    }

    private static func micros(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }

    private func isBlocked(_ one: SocialProfile.ID, _ other: SocialProfile.ID) -> Bool {
        blocks[Block(blocker: one, blocked: other)] != nil || blocks[Block(blocker: other, blocked: one)] != nil
    }

    /// The owner is the viewer, or they have an accepted friendship and
    /// neither blocked the other.
    private func canSee(_ owner: SocialProfile.ID, viewer: SocialProfile.ID) -> Bool {
        owner == viewer || (bonds[Pair(owner, viewer)]?.status == .accepted && !isBlocked(owner, viewer))
    }

    private func readable(_ visit: VisitRow, by viewer: SocialProfile.ID) -> Bool {
        visit.userID == viewer
            || (visit.hiddenAt == nil && visit.deletedAt == nil && visit.visibleAt <= clock && canSee(visit.userID, viewer: viewer))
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

    /// Removes a friendship or a request, and with it the two people's paws on
    /// each other's visits.
    private func endFriendship(_ pair: Pair) {
        guard bonds.removeValue(forKey: pair) != nil else { return }
        for visit in visits.values where pair.has(visit.userID) {
            let other = pair.other(than: visit.userID)
            guard reactions[visit.id]?[other] != nil else { continue }
            reactions[visit.id]?[other] = nil
            touch(visit.id)
        }
    }

    /// A reaction coming or going moves the visit forward in everyone's sync.
    private func touch(_ id: SharedVisit.ID) {
        guard visits[id] != nil else { return }
        visits[id]?.updatedAt = stamp()
    }

    private func card(_ id: SocialProfile.ID) -> SocialProfile? {
        profile(of: id).map { SocialProfile(id: id, handle: $0.handle, displayName: $0.displayName, avatarPath: $0.avatarPath) }
    }

    private func shared(_ visit: VisitRow, for viewer: SocialProfile.ID) -> SharedVisit {
        SharedVisit(
            id: visit.id, userID: visit.userID, placeID: visit.placeID, visitedAt: visit.visitedAt, visibleAt: visit.visibleAt, note: visit.note,
            photoPath: visit.photoPath, thumbPath: visit.thumbPath, updatedAt: visit.updatedAt, isHidden: visit.hiddenAt != nil,
            reactions: (reactions[visit.id] ?? [:])
                .filter { $0.key == viewer || !isBlocked(viewer, $0.key) }
                .sorted { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }
                .map { Reaction(userID: $0.key, createdAt: $0.value) }
        )
    }

    private static func isOwnPath(_ path: String, of user: SocialProfile.ID) -> Bool {
        let prefix = user.rawValue + "/"
        guard path.hasPrefix(prefix) else { return false }
        return path.dropFirst(prefix.count).wholeMatch(
            of: /([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-[A-Za-z0-9]{6,32}(-t)?|avatar-[A-Za-z0-9]{6,32})\.jpg/
        ) != nil
    }

    private static let reservedHandles: Set<String> = [
        "admin", "administrator", "daijin", "help", "moderator", "official", "security", "staff", "support", "system",
    ]
    private static let blockedWords = ["idiot", "moron"]

    /// The server's short word list: a handle may not be a reserved word nor
    /// contain a blocked one; other text may not have a blocked word in it.
    private static func hasBannedWord(_ text: String, inHandle: Bool) -> Bool {
        if inHandle {
            let plain = text.lowercased().replacing("_", with: "")
            return reservedHandles.contains(plain) || blockedWords.contains { plain.contains($0) }
        }
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        return blockedWords.contains { words.contains($0) }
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

    struct SamplePerson: Sendable {
        enum Tie: Sendable {
            case friend, askedYou, youAsked, stranger
        }

        var handle: String
        var name: String
        var tie: Tie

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
        .init(handle: "asha", name: "Asha Raman", tie: .friend),
        .init(handle: "kabir", name: "Kabir Menon", tie: .friend),
        .init(handle: "meera_eats", name: "Meera Iyer", tie: .friend),
        .init(handle: "rohan_k", name: "Rohan Kapoor", tie: .askedYou),
        .init(handle: "tara", name: "Tara Joseph", tie: .youAsked),
        .init(handle: "nikhil", name: "Nikhil Das", tie: .stranger),
        .init(handle: "zoya", name: "Zoya Khan", tie: .stranger),
    ]

    /// Fourteen visits, one per sample picture. One is an hour old, so it is
    /// not yet anyone's to see; one belongs to someone who is not yet a friend.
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
    ]

    private struct World {
        var people: [SocialProfile.ID: Profile?] = [:]
        var places: [PlaceRow] = []
        var visits: [SharedVisit.ID: VisitRow] = [:]
        var reactions: [SharedVisit.ID: [SocialProfile.ID: Date]] = [:]
    }

    /// The same people, places and visits for the same date and catalogue.
    private static func sampleWorld(now: Date, catalogue: SeedCatalogue) -> World {
        var world = World()
        for person in samplePeople {
            world.people[userID(for: person.token)] = Profile(handle: person.handle, displayName: person.name)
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
                reference = PlaceReference(seed.place(now: now))
            }
            let placeID: SharedPlace.ID
            if let known = world.places.first(where: {
                $0.reference.provider == reference.provider && $0.reference.providerPlaceID == reference.providerPlaceID
                    && $0.reference.name == reference.name && (reference.provider != .manual || $0.createdBy == author)
            }) {
                placeID = known.id
            } else {
                placeID = .init(SocialPaths.uuid(named: "place.\(world.places.count)"))
                world.places.append(PlaceRow(id: placeID, reference: reference, createdBy: author))
            }
            let visitedAt = now - sample.hoursAgo * 3600
            let id = SharedVisit.ID(SocialPaths.uuid(named: "scripted.visit.\(index)"))
            let picture = "\(Moment.samplePrefix)\(sample.photo).jpg"
            world.visits[id] = VisitRow(
                id: id, userID: author, placeID: placeID, visitedAt: visitedAt, note: sample.note, photoPath: picture, thumbPath: picture,
                // Sent a minute after the photo was kept.
                updatedAt: visitedAt + 60, deletedAt: nil, hiddenAt: nil
            )
        }
        // Friends of friends give each other paws too.
        func visit(_ number: Int) -> SharedVisit.ID { .init(SocialPaths.uuid(named: "scripted.visit.\(number)")) }
        world.reactions[visit(1)] = [userID(for: "scripted.kabir"): now - 4 * 3600]
        world.reactions[visit(5)] = [userID(for: "scripted.meera_eats"): now - 20 * 3600, userID(for: "scripted.asha"): now - 19 * 3600]
        return world
    }
}

// MARK: - The protocol, as the phone named `thisPhone`

extension ScriptedSocial {
    public func session() async throws -> SocialSession? { session(on: Self.thisPhone) }
    public func signIn(with credential: AppleCredential) async throws -> SocialSession { try await signIn(with: credential, on: Self.thisPhone) }
    public func signOut() async throws { try await signOut(on: Self.thisPhone) }
    public func saveProfile(_ draft: ProfileDraft) async throws -> SocialProfile { try await saveProfile(draft, on: Self.thisPhone) }
    public func deleteAccount() async throws { try await deleteAccount(on: Self.thisPhone) }
    public func push(_ change: SocialChange) async throws { try await push(change, on: Self.thisPhone) }
    public func uploadPhoto(from file: URL, to path: String) async throws { try await uploadPhoto(from: file, to: path, on: Self.thisPhone) }
    public func removePhotos(at paths: [String]) async throws { try await removePhotos(at: paths, on: Self.thisPhone) }
    public func registerPushToken(_ registration: PushRegistration) async throws { try await registerPushToken(registration, on: Self.thisPhone) }
    public func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
        try await changes(after: cursor, limit: limit, on: Self.thisPhone)
    }
    public func fetchPhoto(at path: String, to file: URL) async throws { try await fetchPhoto(at: path, to: file, on: Self.thisPhone) }
    public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
        try await findProfiles(handlePrefix: handlePrefix, on: Self.thisPhone)
    }
    public func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status { try await requestFriend(id, on: Self.thisPhone) }
    public func acceptFriend(_ id: SocialProfile.ID) async throws { try await acceptFriend(id, on: Self.thisPhone) }
    @discardableResult
    public func removeFriend(_ id: SocialProfile.ID) async throws -> Bool { try await removeFriend(id, on: Self.thisPhone) }
    public func block(_ id: SocialProfile.ID) async throws { try await block(id, on: Self.thisPhone) }
    public func unblock(_ id: SocialProfile.ID) async throws { try await unblock(id, on: Self.thisPhone) }
    public func blockedProfiles() async throws -> [BlockedProfile] { try await blockedProfiles(on: Self.thisPhone) }
    public func report(_ report: SocialReport) async throws { try await self.report(report, on: Self.thisPhone) }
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
        public func deleteAccount() async throws { try await server.deleteAccount(on: name) }
        public func push(_ change: SocialChange) async throws { try await server.push(change, on: name) }
        public func uploadPhoto(from file: URL, to path: String) async throws { try await server.uploadPhoto(from: file, to: path, on: name) }
        public func removePhotos(at paths: [String]) async throws { try await server.removePhotos(at: paths, on: name) }
        public func registerPushToken(_ registration: PushRegistration) async throws { try await server.registerPushToken(registration, on: name) }
        public func changes(after cursor: SocialCursor?, limit: Int) async throws -> SocialChanges {
            try await server.changes(after: cursor, limit: limit, on: name)
        }
        public func fetchPhoto(at path: String, to file: URL) async throws { try await server.fetchPhoto(at: path, to: file, on: name) }
        public func findProfiles(handlePrefix: String) async throws -> [SocialProfile] {
            try await server.findProfiles(handlePrefix: handlePrefix, on: name)
        }
        public func requestFriend(_ id: SocialProfile.ID) async throws -> Friendship.Status { try await server.requestFriend(id, on: name) }
        public func acceptFriend(_ id: SocialProfile.ID) async throws { try await server.acceptFriend(id, on: name) }
        @discardableResult
        public func removeFriend(_ id: SocialProfile.ID) async throws -> Bool { try await server.removeFriend(id, on: name) }
        public func block(_ id: SocialProfile.ID) async throws { try await server.block(id, on: name) }
        public func unblock(_ id: SocialProfile.ID) async throws { try await server.unblock(id, on: name) }
        public func blockedProfiles() async throws -> [BlockedProfile] { try await server.blockedProfiles(on: name) }
        public func report(_ report: SocialReport) async throws { try await server.report(report, on: name) }
    }
}

extension AppleCredential {
    /// A made-up credential for `ScriptedSocial`: the same name is always the
    /// same person, and a pretend friend's handle signs in as them.
    public static func scripted(_ name: String) -> AppleCredential {
        AppleCredential(identityToken: "scripted.\(name)", nonce: "scripted-nonce")
    }
}
