import Foundation
import GRDB

// Plans, left notes, replies and favourites as this phone has them: the
// server's last answer, whole, with what the user did since laid over it. A
// change shows at once, and one the server refuses is gone again when its row is.

extension SocialStore {
    // MARK: - Plans

    /// The plans the user is in: those that wait for their answer first, then
    /// what is coming, then what was called off or is just over. Plans the
    /// user called off themselves aren't here.
    public func plans(now: Date = .now) async throws -> [PlanItem] {
        try await writer.read { db in
            guard let scene = try TogetherScene(db) else { return [] }
            func rank(_ plan: PlanItem) -> Int { plan.needsAnswer ? 0 : plan.isPast ? 3 : plan.status == .cancelled ? 2 : 1 }
            return scene.plans(now: now).sorted { one, other in
                if rank(one) != rank(other) { return rank(one) < rank(other) }
                if one.startsAt != other.startsAt { return one.isPast ? one.startsAt > other.startsAt : one.startsAt < other.startsAt }
                return one.id.rawValue < other.id.rawValue
            }
        }
    }

    /// One plan, or `nil` when it is over, left, or not the user's to see.
    public func plan(_ id: SharedPlan.ID, now: Date = .now) async throws -> PlanItem? {
        try await writer.read { db in try TogetherScene(db)?.plans(now: now).first { $0.id == id } }
    }

    // MARK: - Left notes

    public func notes() async throws -> NoteBox {
        try await writer.read { db in try TogetherScene(db)?.noteBox ?? NoteBox() }
    }

    /// Sealed notes for the user at one of the journal's places, or a starter
    /// place, newest first. Those are what going there will open.
    public func notes(waitingAt place: Place) async throws -> [NoteItem] {
        try await notes().sealed.filter { $0.spot.isSame(as: place) }
    }

    // MARK: - Replies

    /// What was said about one visit, one thread for each other person, the
    /// one with the newest line first. Under a friend's visit that is at most one.
    public func replyThreads(on visitID: SharedVisit.ID) async throws -> [ReplyThread] {
        try await writer.read { db in try TogetherScene(db)?.threads.filter { $0.visitID == visitID } ?? [] }
    }

    /// The thread a reply is in, for a notice about it: the newest line may be
    /// another by the time it is tapped. `nil` when the reply was taken back.
    public func replyThread(containing id: VisitReply.ID) async throws -> ReplyThread? {
        try await writer.read { db in try TogetherScene(db)?.threads.first { $0.lines.contains { $0.id == id } } }
    }

    /// Lines nobody has looked at yet, by visit.
    public func unreadReplies() async throws -> [SharedVisit.ID: Int] {
        try await writer.read { db in
            Dictionary((try TogetherScene(db)?.threads ?? []).map { ($0.visitID, $0.unreadCount) }, uniquingKeysWith: +).filter { $0.value > 0 }
        }
    }

    /// The thread with `person` about this visit was on screen, as far as it
    /// goes now. Told to no one.
    public func markRepliesSeen(on visitID: SharedVisit.ID, with person: SocialProfile.ID) async throws {
        try await writer.write { db in
            guard let thread = try TogetherScene(db)?.threads.first(where: { $0.visitID == visitID && $0.person.id == person }),
                  let newest = thread.lines.last(where: { !$0.isMine })?.at else { return }
            try ReplySeen(visitID: visitID, personID: person, seenAt: newest).save(db)
        }
    }

    // MARK: - Favourites

    /// Up to four, in the person's own order. Also the user's own.
    public func favourites(of id: SocialProfile.ID) async throws -> [TogetherPlace] {
        try await writer.read { db in
            (try TogetherScene(db)?.together.favourites ?? []).filter { $0.userID == id }.sorted { $0.position < $1.position }.map(\.spot)
        }
    }

    // MARK: - Where to go

    /// Places the user wants to go to and a friend said "want to go" about, on
    /// any visit this phone can see. The most wanted first.
    ///
    /// - Parameter saved: The user's own list, from the journal.
    public func sharedWants(saved: [Place]) async throws -> [SharedWant] {
        let told = try await toldPlaces()
        return saved.compactMap { place in
            let friends = Dictionary(
                told.filter { $0.isWant && $0.spot.isSame(as: place) }.map { ($0.friend.id, $0.friend) }, uniquingKeysWith: { first, _ in first }
            ).values.sorted { ($0.displayName, $0.handle) < ($1.displayName, $1.handle) }
            return friends.isEmpty ? nil : SharedWant(place: place, friends: friends)
        }.sorted { ($1.friends.count, $0.place.name) < ($0.friends.count, $1.place.name) }
    }

    /// Up to six places to propose to these friends, best first.
    ///
    /// - Parameters:
    ///   - friends: Those the plan is for.
    ///   - own: The user's places, from the journal: `OwnPlace.all`.
    ///   - city: Only places there.
    public func planIdeas(for friends: [SocialProfile.ID], own: [OwnPlace], in city: City? = nil) async throws -> [PlanIdea] {
        PlanIdeas.best(for: Set(friends), told: try await toldPlaces(), own: own, in: city)
    }

    /// Where friends have been and where they said they want to go.
    func toldPlaces() async throws -> [ToldPlace] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            let friends = try Self.shownFriendIDs(db)
            let items = try Self.items(try SharedVisit.filter(Column("hidden") == false).order(Column("visitedAt").desc, Column("id")).fetchAll(db), me: me, db)
            let profiles = Dictionary(uniqueKeysWithValues: try SocialProfile.fetchAll(db).map { ($0.id, $0) })
            return items.flatMap { item -> [ToldPlace] in
                let spot = TogetherPlace(item)
                var told = item.visit.reactions.compactMap { given -> ToldPlace? in
                    guard given.kind == .want, friends.contains(given.userID), let friend = profiles[given.userID] else { return nil }
                    return ToldPlace(spot: spot, friend: friend, isWant: true, at: given.createdAt)
                }
                if friends.contains(item.author.id) { told.append(ToldPlace(spot: spot, friend: item.author, isWant: false, at: item.visit.visitedAt)) }
                return told
            }
        }
    }

    static func friendIDs(_ db: Database) throws -> Set<SocialProfile.ID> {
        try SocialProfile.ID.fetchSet(db, sql: "SELECT userID FROM friendship WHERE status = 'accepted'")
    }

    // MARK: - Changes on their way up

    /// Writes down what the user did. It shows from now on.
    ///
    /// - Returns: Its number, or `nil` when there is nothing to send: it was
    ///   made on this phone, never sent, and is now taken away.
    func queue(_ change: TogetherChange, now: Date) async throws -> Int64? {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), account.handle != nil else { throw SocialError.signedOut }
            let waiting = try TogetherRow.order(Column("number")).fetchAll(db)
            let about = waiting.filter { $0.change.subject == change.subject }
            if change.isRemoval {
                // Nothing said of it before goes up any more, also what a day's
                // limit holds back.
                for row in about { try row.delete(db) }
                // Nor does what was to be said on a plan the user is out of.
                for row in waiting where row.change.plan == change.subject { try row.delete(db) }
                // The maker takes back what never left the phone.
                let wasSent = about.contains { $0.touchedAt != nil && $0.refusedAt == nil }
                let isKnown = try Self.answer(db)?.has(change.subject) ?? false
                if !wasSent, !isKnown, about.contains(where: \.change.isMaking) { return nil }
            } else {
                for row in about where row.touchedAt == nil && row.change.isReplaced(by: change) { try row.delete(db) }
                if case .openNote = change, let same = about.first(where: { $0.change == change }) { return same.number }
            }
            var change = change
            if case .savePlan(var draft) = change {
                draft.again = try Self.askedAgain(by: draft, over: waiting, account: account, db)
                change = .savePlan(draft)
            }
            var row = TogetherRow(change: change, queuedAt: now)
            try row.insert(db)
            return row.number
        }
    }

    /// Whom the user put on a plan that is there already. If one of them had
    /// left, the server asks them again.
    private static func askedAgain(
        by draft: PlanDraft, over waiting: [TogetherRow], account: SignedIn, _ db: Database
    ) throws -> [SocialProfile.ID] {
        // A draft this one replaces before it was sent.
        let earlier = waiting.flatMap { row -> [SocialProfile.ID] in
            if row.touchedAt == nil, case .savePlan(let old) = row.change, old.id == draft.id { old.again ?? [] } else { [] }
        }
        if let again = draft.again { return draft.people.filter { again.contains($0) || earlier.contains($0) } }
        let known = try knownProfiles(account, db)
        var all = try answer(db) ?? Together(serverTime: account.signedInAt)
        for row in waiting { all = all.applying(row.change, by: account.profile, at: row.queuedAt, known: known) }
        // A new plan has nobody who could have left.
        guard let plan = all.plans.first(where: { $0.id == draft.id }) else { return [] }
        return draft.people.filter { id in earlier.contains(id) || !plan.people.contains { $0.id == id } }
    }

    func waitingChanges() async throws -> [TogetherRow] {
        try await writer.read { db in try TogetherRow.order(Column("number")).fetchAll(db) }
    }

    /// Written before the call. `false` when it was taken back meanwhile.
    func markTouched(change number: Int64, now: Date) async throws -> Bool {
        try await writer.write { db in
            guard var row = try TogetherRow.fetchOne(db, key: number) else { return false }
            row.touchedAt = row.touchedAt ?? now
            try row.update(db)
            return true
        }
    }

    /// The server took it. It becomes part of the last answer, and an answer
    /// asked for before this is too old now.
    ///
    /// - Parameter words: What a note says, for `.openNote`.
    func confirm(change number: Int64, words: String? = nil) async throws {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), let row = try TogetherRow.fetchOne(db, key: number) else { return }
            var answer = try Self.answer(db) ?? Together(serverTime: row.queuedAt)
            answer = answer.applying(row.change, by: account.profile, at: row.queuedAt, known: try Self.knownProfiles(account, db))
            if case .openNote(let id) = row.change, let words, let index = answer.notes.firstIndex(where: { $0.id == id }) {
                answer.notes[index].text = words
            }
            try Self.keep(answer, db)
            try row.delete(db)
            try db.execute(sql: "UPDATE signedIn SET togetherEdition = togetherEdition + 1")
        }
    }

    /// The server won't take it, now or later. What it showed is gone with it.
    func drop(change number: Int64) async throws {
        _ = try await writer.write { db in try TogetherRow.deleteOne(db, key: number) }
    }

    /// The server won't take this reply, or line on a plan. It stays, as not sent, with what the user wrote.
    func refuse(change number: Int64, now: Date) async throws {
        try await writer.write { db in try db.execute(sql: "UPDATE togetherOutbox SET refusedAt = ? WHERE number = ?", arguments: [now, number]) }
    }

    /// The user wants a refused reply, or line on a plan, sent again as it is.
    ///
    /// - Returns: `nil` when it isn't there any more.
    func retry(words id: String) async throws -> TogetherRow? {
        try await writer.write { db in
            guard var row = try TogetherRow.fetchAll(db).first(where: { $0.refusedAt != nil && $0.change.subject == id }) else { return nil }
            row.refusedAt = nil
            try row.update(db)
            return row
        }
    }

    /// The user reported a line: it leaves their screens at once.
    func hideReported(line id: String) async throws {
        try await writer.write { db in
            guard var answer = try Self.answer(db) else { return }
            answer.notes.removeAll { $0.id.rawValue == id }
            answer.replies.removeAll { $0.id.rawValue == id }
            for index in answer.plans.indices { answer.plans[index].lines.removeAll { $0.id.rawValue == id } }
            try Self.keep(answer, db)
            try db.execute(sql: "UPDATE signedIn SET togetherEdition = togetherEdition + 1")
        }
    }

    // MARK: - What the server answered

    /// Takes in a whole answer.
    ///
    /// - Parameter edition: What `SignedIn.togetherEdition` was before asking.
    /// - Returns: Pictures nothing here shows any more, or `nil` when the
    ///   answer is older than something this phone changed since.
    func take(_ together: Together, for userID: SocialProfile.ID, edition: Int) async throws -> [String]? {
        try await writer.write { db in
            guard let account = try SignedIn.fetchOne(db), account.userID == userID else { return [] }
            guard account.togetherEdition == edition else { return nil }
            let shownBefore = try Self.referencedPaths(db)
            try Self.noteMoves(from: try Self.answer(db), to: together, me: userID, db)
            try Self.keep(together, db)
            try Self.dropTogetherWithStrangers(db)
            let visits = Set(together.replies.map(\.visitID.rawValue))
            for seen in try ReplySeen.fetchAll(db) where !visits.contains(seen.visitID.rawValue) { try seen.delete(db) }
            return shownBefore.subtracting(try Self.referencedPaths(db)).sorted()
        }
    }

    /// Which plans the user was asked about a second time.
    private static func noteMoves(from old: Together?, to new: Together, me: SocialProfile.ID, _ db: Database) throws {
        func asked(_ plan: SharedPlan?) -> Date? { plan?.people.first { $0.id == me }?.askedAt }
        for id in try SharedPlan.ID.fetchAll(db, sql: "SELECT planID FROM movedPlan") where !new.plans.contains(where: { $0.id == id }) {
            try db.execute(sql: "DELETE FROM movedPlan WHERE planID = ?", arguments: [id])
        }
        for plan in new.plans where plan.ownerID != me {
            guard let before = asked(old?.plans.first { $0.id == plan.id }), let now = asked(plan), now > before + 0.001 else { continue }
            try db.execute(sql: "INSERT OR IGNORE INTO movedPlan (planID) VALUES (?)", arguments: [plan.id])
        }
    }

    static func answer(_ db: Database) throws -> Together? {
        guard let text = try String.fetchOne(db, sql: "SELECT answer FROM togetherAnswer") else { return nil }
        return try JSONDecoder().decode(Together.self, from: Data(text.utf8))
    }

    static func keep(_ answer: Together, _ db: Database) throws {
        let text = String(decoding: try JSONEncoder().encode(answer), as: UTF8.self)
        try db.execute(sql: "INSERT INTO togetherAnswer (id, answer) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET answer = excluded.answer", arguments: [text])
    }

    static func knownProfiles(_ account: SignedIn, _ db: Database) throws -> [SocialProfile.ID: SocialProfile] {
        var known = Dictionary(uniqueKeysWithValues: try SocialProfile.fetchAll(db).map { ($0.id, $0) })
        known[account.userID] = account.profile
        return known
    }

    static func visitAuthors(_ db: Database) throws -> [SharedVisit.ID: SocialProfile.ID] {
        Dictionary(uniqueKeysWithValues: try SharedVisit.fetchAll(db).map { ($0.id, $0.userID) })
    }

    /// Removes what is kept of, and waiting for, people who aren't friends any
    /// more. A person is out of a friend's plan only once blocked.
    static func dropTogetherWithStrangers(_ db: Database) throws {
        guard let me = try SignedIn.fetchOne(db)?.userID else { return }
        let friends = try friendIDs(db), authors = try visitAuthors(db)
        let blocked = try SocialProfile.ID.fetchSet(db, sql: "SELECT id FROM blockedProfile")
        let old = try answer(db)
        if let old {
            let left = old.limited(to: friends, of: me, blocked: blocked, authors: authors)
            if left != old { try keep(left, db) }
        }
        for var row in try TogetherRow.fetchAll(db) {
            switch row.change {
            case .savePlan(var draft):
                let left = draft.people.filter(friends.contains)
                if left.isEmpty { try row.delete(db) } else if left != draft.people {
                    draft.people = left
                    draft.again = draft.again?.filter(friends.contains)
                    row.change = .savePlan(draft)
                    try row.update(db)
                }
            case .leaveNote(let draft):
                if !friends.contains(draft.readerID) { try row.delete(db) }
            case .sendReply(let draft):
                let other = draft.guestID == me ? authors[draft.visitID] : draft.guestID
                if other.map(friends.contains) != true { try row.delete(db) }
            case .answerPlan(let id, _, _), .leavePlan(let id):
                if let plan = old?.plans.first(where: { $0.id == id }), plan.ownerID != me, !friends.contains(plan.ownerID) { try row.delete(db) }
            case .sayInPlan(let draft):
                if let plan = old?.plans.first(where: { $0.id == draft.planID }), plan.ownerID != me, !friends.contains(plan.ownerID) { try row.delete(db) }
            default: break
            }
        }
    }
}

private extension Together {
    func has(_ subject: String) -> Bool {
        plans.contains { plan in plan.id.rawValue == subject || plan.lines.contains { $0.id.rawValue == subject } } || notes.contains { $0.id.rawValue == subject } || replies.contains { $0.id.rawValue == subject }
    }
}

/// The last answer with the waiting changes over it, and the people in it,
/// read in one go so every screen sees the same.
struct TogetherScene {
    let me: SocialProfile
    let account: SignedIn
    let together: Together
    /// What a change on its way is about.
    let waiting: Set<String>
    /// Replies and lines on plans the server refused.
    private let unsent: Set<String>
    /// Who in each plan the user hid. They are in nothing here.
    private let hidden: [SharedPlan.ID: [SharedPlan.Person]]
    private let known: [SocialProfile.ID: SocialProfile]
    private let authors: [SharedVisit.ID: SocialProfile.ID]
    private let seen: [String: Date]
    private let moved: Set<SharedPlan.ID>
    private let muted: Set<SocialProfile.ID>

    init?(_ db: Database) throws {
        guard let account = try SignedIn.fetchOne(db) else { return nil }
        self.account = account
        me = account.profile
        known = try SocialStore.knownProfiles(account, db)
        authors = try SocialStore.visitAuthors(db)
        let rows = try TogetherRow.order(Column("number")).fetchAll(db)
        waiting = Set(rows.filter { $0.refusedAt == nil }.map(\.change.subject))
        unsent = Set(rows.filter { $0.refusedAt != nil }.map(\.change.subject))
        var all = try SocialStore.answer(db) ?? Together(serverTime: account.signedInAt)
        // Taken back in an earlier session, and the server hasn't heard of it yet.
        for owed in try OwedChange.filter(Column("userID") == account.userID).order(Column("number")).fetchAll(db) {
            all = all.applying(owed.change, by: me, at: owed.queuedAt, known: known)
        }
        for row in rows { all = all.applying(row.change, by: me, at: row.queuedAt, known: known) }
        let hiddenIDs = try SocialStore.hiddenIDs(db)
        hidden = Dictionary(all.plans.map { plan in (plan.id, plan.people.filter { hiddenIDs.contains($0.id) }) }, uniquingKeysWith: { first, _ in first })
        var shown = all.limited(
            to: try SocialStore.shownFriendIDs(db), of: me.id, blocked: try SocialProfile.ID.fetchSet(db, sql: "SELECT id FROM blockedProfile"), authors: authors
        )
        for index in shown.plans.indices {
            shown.plans[index].people.removeAll { hiddenIDs.contains($0.id) }
            shown.plans[index].lines.removeAll { hiddenIDs.contains($0.authorID) }
        }
        together = shown
        moved = try SharedPlan.ID.fetchSet(db, sql: "SELECT planID FROM movedPlan")
        muted = try SocialStore.mutedIDs(db)
        seen = Dictionary(
            uniqueKeysWithValues: try ReplySeen.fetchAll(db).map { ("\($0.visitID.rawValue).\($0.personID.rawValue)", $0.seenAt) }
        )
    }

    func plans(now: Date) -> [PlanItem] {
        together.plans.compactMap { plan in
            let isMine = plan.ownerID == me.id
            guard now < plan.startsAt + SharedPlan.staysAfter, !(isMine && plan.status == .cancelled) else { return nil }
            return item(plan, now: now)
        }
    }

    func item(_ plan: SharedPlan, now: Date) -> PlanItem? {
        guard let owner = plan.ownerID == me.id ? me : plan.people.first(where: { $0.id == plan.ownerID })?.profile ?? known[plan.ownerID] else { return nil }
        let isMine = plan.ownerID == me.id
        let mine = plan.people.first { $0.id == me.id }
        let options = plan.options.map { option in
            PlanItem.Option(
                id: option.id, spot: option.spot, voters: plan.people.filter { $0.votes.contains(option.id) }.map(\.profile),
                isVotedByMe: mine?.votes.contains(option.id) == true
            )
        }
        func rank(_ person: SharedPlan.Person) -> Int { person.id == plan.ownerID ? 0 : person.answer == .in ? 1 : person.answer == nil ? 2 : 3 }
        let people = plan.people.sorted {
            (rank($0), $0.profile.displayName, $0.id.rawValue) < (rank($1), $1.profile.displayName, $1.id.rawValue)
        }
        let lines = plan.lines.sorted { ($0.at, $0.id.rawValue) < ($1.at, $1.id.rawValue) }.map { line in
            PlanItem.Line(
                id: line.id, author: self.author(of: line, on: plan), text: line.text, isMine: line.authorID == me.id, at: line.at,
                isWaiting: waiting.contains(line.id.rawValue), isNotSent: unsent.contains(line.id.rawValue)
            )
        }
        let isPast = plan.startsAt <= now
        let answer = isMine ? .in : mine?.answer
        return PlanItem(
            id: plan.id, owner: owner, isMine: isMine, startsAt: plan.startsAt, status: plan.status, options: options,
            settled: plan.settledOptionID.flatMap { id in options.first { $0.id == id } }, people: people, myAnswer: answer,
            needsAnswer: answer == nil && !isPast && plan.status != .cancelled, isPast: isPast, isWaiting: waiting.contains(plan.id.rawValue),
            hiddenIDs: (hidden[plan.id] ?? []).map(\.id), hiddenGoingCount: (hidden[plan.id] ?? []).count { $0.answer == .in },
            hasBlockedPerson: together.plansWithBlocked.contains(plan.id), lines: lines, wasMoved: moved.contains(plan.id)
        )
    }

    private func author(of line: PlanLine, on plan: SharedPlan) -> SocialProfile? {
        line.authorID == me.id ? me : plan.people.first { $0.id == line.authorID }?.profile ?? known[line.authorID]
    }

    var noteBox: NoteBox {
        let items = together.notes.sorted { ($1.createdAt, $0.id.rawValue) < ($0.createdAt, $1.id.rawValue) }.map(item)
        return NoteBox(
            sealed: items.filter { !$0.isMine && $0.state == .sealed },
            opened: items.filter { !$0.isMine && $0.state != .sealed },
            left: items.filter(\.isMine)
        )
    }

    func item(_ note: LeftNote) -> NoteItem {
        let isMine = note.author.id == me.id
        let state: NoteItem.State = if note.thankedAt != nil { .thanked } else if isMine || note.openedAt == nil { .sealed } else if note.text == nil {
            .opening
        } else { .opened }
        let person = isMine ? note.reader : note.author
        return NoteItem(
            id: note.id, person: known[person.id] ?? person, isMine: isMine, spot: note.spot, text: isMine || state != .sealed ? note.text : nil,
            leftAt: note.createdAt, state: state, isWaiting: waiting.contains(note.id.rawValue)
        )
    }

    /// Every thread, the one with the newest line first.
    var threads: [ReplyThread] {
        struct Key: Hashable {
            var visit: SharedVisit.ID
            var person: SocialProfile.ID
        }
        let grouped = Dictionary(grouping: together.replies) { reply in
            reply.other(than: me.id, authors: authors).map { Key(visit: reply.visitID, person: $0) }
        }
        return grouped.compactMap { key, replies -> ReplyThread? in
            guard let key, let person = known[key.person], let guest = replies.first?.guestID else { return nil }
            let seenAt = seen["\(key.visit.rawValue).\(key.person.rawValue)"] ?? account.signedInAt
            return ReplyThread(
                visitID: key.visit, person: person, guestID: guest,
                lines: replies.sorted { ($0.createdAt, $0.id.rawValue) < ($1.createdAt, $1.id.rawValue) }.map { reply in
                    let isMine = reply.senderID == me.id
                    return .init(
                        id: reply.id, text: reply.text, isMine: isMine, at: reply.createdAt, isNew: !isMine && reply.createdAt > seenAt,
                        isWaiting: waiting.contains(reply.id.rawValue), isNotSent: unsent.contains(reply.id.rawValue)
                    )
                }
            )
        }.sorted { ($1.lines.last?.at ?? .distantPast, $0.id) < ($0.lines.last?.at ?? .distantPast, $1.id) }
    }

    /// What friends did here that is about the user.
    ///
    /// - Parameter item: Looks up a visit this phone holds.
    func activity(since seen: Date, visit item: (SharedVisit.ID) -> FeedItem?) -> [SocialActivity] {
        var all: [SocialActivity] = []
        func add(_ id: String, _ kind: SocialActivity.Kind, _ profile: SocialProfile, _ at: Date, plan: PlanItem? = nil, note: NoteItem? = nil) {
            all.append(SocialActivity(
                id: id, kind: kind, profile: profile, plan: plan, note: note, at: at, isNew: at > seen, isMuted: muted.contains(profile.id)
            ))
        }
        // Whether a plan is over is a question for its page, by the page's own clock.
        for plan in together.plans {
            guard let shown = self.item(plan, now: together.serverTime) else { continue }
            let id = plan.id.rawValue
            // One for each plan, however much was said.
            if plan.status != .cancelled, let line = shown.lines.last(where: { !$0.isMine }), let author = line.author {
                add("plan.line.\(line.id.rawValue)", .planLine, author, line.at, plan: shown)
            }
            if shown.isMine {
                guard plan.status != .cancelled else { continue }
                for person in plan.people where person.id != me.id {
                    guard let answer = person.answer, let at = person.answeredAt else { continue }
                    add("plan.answer.\(id).\(person.id.rawValue).\(answer.rawValue)", .planAnswered(answer), person.profile, at, plan: shown)
                }
            } else {
                // Called off before the user ever heard of it is still one line, not two.
                if plan.status != .cancelled, let mine = plan.people.first(where: { $0.id == me.id }) {
                    add("plan.asked.\(id)", .planAsked, shown.owner, mine.askedAt, plan: shown)
                }
                if plan.status == .settled { add("plan.settled.\(id)", .planSettled, shown.owner, plan.updatedAt, plan: shown) }
                if plan.status == .cancelled { add("plan.cancelled.\(id)", .planCancelled, shown.owner, plan.updatedAt, plan: shown) }
            }
        }
        for note in together.notes {
            let shown = self.item(note)
            // When the user could first hear of it, so that it is news then.
            if !shown.isMine { add("note.\(note.id.rawValue)", .noteLeft, shown.person, note.createdAt + LeftNote.toldAfter, note: shown) }
            if shown.isMine, let at = note.thankedAt {
                add("note.thanks.\(note.id.rawValue)", .noteThanked, shown.person, at + LeftNote.toldAfter, note: shown)
            }
        }
        // One line for each thread, however much was said.
        for thread in threads {
            guard let line = thread.lines.last(where: { !$0.isMine }) else { continue }
            all.append(SocialActivity(
                id: "reply.\(line.id.rawValue)", kind: .reply, profile: thread.person, visit: item(thread.visitID), at: line.at,
                isNew: line.isNew && line.at > seen, isMuted: muted.contains(thread.person.id)
            ))
        }
        return all
    }
}
