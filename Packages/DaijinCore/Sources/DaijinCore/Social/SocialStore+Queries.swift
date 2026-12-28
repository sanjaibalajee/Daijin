import Foundation
import GRDB

// What the Friends screens read. None of it holds money, and none of it is
// this user's own journal: that stays in the journal's file.

/// A friend's visit as the feed shows it.
public struct FeedItem: Identifiable, Hashable, Sendable {
    /// With its paws.
    public var visit: SharedVisit
    public var author: SocialProfile
    public var place: SharedPlace
    public var isPawedByMe: Bool
    /// The user said they want to go there too.
    public var isWantedByMe = false

    public var id: SharedVisit.ID { visit.id }
    public var pawCount: Int { visit.reactions.count { $0.kind == .paw } }

    /// Apple's identifier when this is an Apple place. The server holds
    /// nothing else of such a place: the screen looks its name and spot up
    /// from this, and until that answers shows `placeName` and `coordinate`.
    public var applePlaceID: String? {
        place.reference.provider == .apple ? place.reference.providerPlaceID : nil
    }

    /// The catalogue's name, the author's own for a place they added, or for
    /// an Apple place the name they typed, if they typed one.
    public var placeName: String? { place.reference.name ?? visit.placeLabel }

    /// Where the place is; for an Apple place, where the author's photo was taken.
    public var coordinate: Coordinate? { place.reference.coordinate ?? visit.coordinate }
}

/// One week of the feed.
public struct FeedWeek: Identifiable, Hashable, Sendable {
    public var interval: DateInterval
    /// Newest first.
    public var items: [FeedItem]

    public var id: Date { interval.start }
}

/// A friend who has been to a place the user is looking at.
public struct PlaceCompanion: Identifiable, Hashable, Sendable {
    public var profile: SocialProfile
    public var visitCount: Int
    public var lastVisitAt: Date
    /// The thumbnail of their newest photo there.
    public var thumbPath: String?

    public var id: SocialProfile.ID { profile.id }
}

public struct FriendRequest: Identifiable, Hashable, Sendable {
    public var profile: SocialProfile
    public var askedAt: Date

    public var id: SocialProfile.ID { profile.id }
}

public struct FriendRequests: Hashable, Sendable {
    /// People who asked this user, newest first.
    public var incoming: [FriendRequest]
    /// People this user asked and who haven't answered.
    public var outgoing: [FriendRequest]
}

/// One place on a friend's profile.
public struct FriendPlace: Identifiable, Hashable, Sendable {
    public var place: SharedPlace
    public var visitCount: Int
    public var lastVisitAt: Date
    public var thumbPath: String?
    /// For an Apple place, from the friend's newest visit there that has one:
    /// their own name for it and where their photo was taken.
    public var label: String?
    public var photoCoordinate: Coordinate?

    public var id: SharedPlace.ID { place.id }
    /// See `FeedItem.applePlaceID`.
    public var applePlaceID: String? {
        place.reference.provider == .apple ? place.reference.providerPlaceID : nil
    }
    public var name: String? { place.reference.name ?? label }
    public var coordinate: Coordinate? { place.reference.coordinate ?? photoCoordinate }
}

/// Everything a friend's profile shows.
public struct FriendPage: Hashable, Sendable {
    public var profile: SocialProfile
    /// `nil` for someone found by handle and not asked yet.
    public var friendship: Friendship?
    /// Most recently visited first. Empty unless the friendship is accepted.
    public var places: [FriendPlace]
    /// Newest first.
    public var visits: [FeedItem]
}

/// The user's own profile, with what this phone knows about their sharing.
public struct MyProfile: Hashable, Sendable {
    public var session: SocialSession
    public var avatarPath: String?
    public var friendCount: Int
    /// Visits friends can see or soon will.
    public var sharedVisitCount: Int
    /// Visits, paws and changes to plans, notes, replies and favourites not
    /// yet confirmed by the server. Not what it refused: nothing waits there.
    public var waitingCount: Int
    /// Earlier visits stay private from this moment back, unless picked one by one.
    public var sharingSince: Date?
    public var about = ""
    /// The moderator stopped this account: the server takes nothing from it.
    public var isSuspended = false
    /// Whether people who search for the handle find the user. Friends and an
    /// invitation do either way.
    public var isFindable = true
    /// A read has run to its end since signing in. Before that an empty list
    /// of friends says nothing.
    public var hasRead = false

    /// What is uploaded has grown since the user agreed to it: ask, then `SocialSync.agree`.
    public var needsAgreement: Bool { session.needsAgreement }
}

/// Something a friend did that is about the user.
public struct SocialActivity: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case paw
        case want
        /// They wanted to go where the user went, and since then they did.
        case went
        /// The two became friends.
        case friend
        /// They asked the user to a plan.
        case planAsked
        /// They picked the place of a plan the user is asked to.
        case planSettled
        case planCancelled
        /// They answered a plan the user made.
        case planAnswered(SharedPlan.Answer)
        /// They left the user a note. What it says is not in here.
        case noteLeft
        /// They thanked the user for a note.
        case noteThanked
        /// They wrote about a visit, theirs or the user's.
        case reply
        /// They wrote to everybody on a plan. The newest line of each plan, in `plan.lines`.
        case planLine
    }

    public var id: String
    public var kind: Kind
    public var profile: SocialProfile
    /// The visit it is about: the user's own, the friend's when they went
    /// where the user had been, or for a reply either one's.
    public var visit: FeedItem?
    public var plan: PlanItem?
    public var note: NoteItem?
    public var at: Date
    /// Since the list was last looked at.
    public var isNew: Bool
    /// The user muted them. The list may still show it.
    public var isMuted = false

    /// Whether to tell the user of it, as a notice and in the number on the
    /// tab. Nothing a muted friend does, but for a plan the user is on: that it
    /// has another time or place, or was called off. Otherwise the user would go there alone.
    public var isTold: Bool {
        guard isNew, isMuted else { return isNew }
        return switch kind {
        case .planCancelled: true
        case .planAsked: plan?.wasMoved == true
        default: false
        }
    }
}

public struct SocialBadge: Hashable, Sendable {
    public var requestCount = 0
    /// Friends' visits that became visible since the feed was last looked at.
    public var newVisitCount = 0
    /// Everything else friends did since that list was last looked at: paws,
    /// wants, new friends, plans, notes and replies.
    public var newActivityCount = 0

    public init(requestCount: Int = 0, newVisitCount: Int = 0, newActivityCount: Int = 0) {
        self.requestCount = requestCount
        self.newVisitCount = newVisitCount
        self.newActivityCount = newActivityCount
    }

    public var total: Int { requestCount + newVisitCount + newActivityCount }
}

/// Where one of the user's own visits stands.
public enum ShareStatus: Hashable, Sendable {
    case notShared
    /// Queued, not yet confirmed by the server.
    case waiting
    case shared
    /// A tombstone is on its way.
    case removing
    /// The server won't take it as it is. It isn't sent again until it changes.
    case refused
    /// The server has it and shows it to nobody, after reports.
    case hidden
    /// The account is stopped: nothing of it shows, and nothing is sent.
    case suspended
}

/// Who sees one of the user's own visits now, by the server's last word, and
/// what is still on its way there. A choice made offline has changed nothing yet.
public struct ShareState: Hashable, Sendable {
    public var status: ShareStatus
    /// Whom the server shows it to. `.onlyMe` where it never had the visit, was
    /// told to forget it, or shows it to nobody.
    public var confirmed: Visit.Audience
    /// When they first can. `nil` until a read has said so.
    public var visibleAt: Date?
    /// What the user chose, while that is on its way and makes a difference.
    public var pending: Visit.Audience?

    /// Fewer people are to see it than still do: "Friends still see this until it is sent".
    public var stillSeenByMore: Bool {
        pending.map { $0.reach < confirmed.reach } ?? false
    }

    static let none = ShareState(status: .notShared, confirmed: .onlyMe)
}

private extension SharedVisit.Audience {
    var inJournal: Visit.Audience { self == .close ? .closeFriends : .friends }
}

extension SocialStore {
    // MARK: - Feed

    /// Friends' visits by week, newest first. The user's own visits are not in
    /// here, and neither is anything hidden after reports or of a muted friend.
    public func feed(calendar: Calendar, limit: Int? = nil) async throws -> [FeedWeek] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            // Left out here and not after, so that a feed shorter than the limit is all there is.
            var request = SharedVisit.filter(Column("userID") != me && Column("hidden") == false).filter(sql: Self.isNotMuted)
                .filter(sql: "sharedVisit.id NOT IN (SELECT visitID FROM reportedVisit WHERE userID = (SELECT userID FROM signedIn))")
                .order(Column("visitedAt").desc, Column("id"))
            if let limit { request = request.limit(limit) }
            let items = try Self.items(try request.fetchAll(db), me: me, db)
            let weeks = Dictionary(grouping: items) { calendar.dateInterval(of: .weekOfYear, for: $0.visit.visitedAt)?.start ?? $0.visit.visitedAt }
            return weeks.keys.sorted(by: >).map { start in
                FeedWeek(
                    interval: calendar.dateInterval(of: .weekOfYear, for: start) ?? DateInterval(start: start, duration: 7 * 86_400),
                    items: weeks[start] ?? []
                )
            }
        }
    }

    /// Visits with their author, place and paws. One whose author or place
    /// this phone doesn't hold is left out, and so is everything of somebody
    /// the user hid.
    static func items(_ visits: [SharedVisit], me: SocialProfile.ID, _ db: Database) throws -> [FeedItem] {
        let profiles = Dictionary(uniqueKeysWithValues: try SocialProfile.fetchAll(db).map { ($0.id, $0) })
        let places = Dictionary(uniqueKeysWithValues: try SharedPlace.fetchAll(db).map { ($0.id, $0) })
        // Only those of the visits asked for, unless that is a list too long for a query.
        let ids = visits.map(\.id)
        let theirs = ids.count <= 500 ? StoredReaction.filter(ids.contains(Column("visitID"))) : StoredReaction.all()
        let reactions = Dictionary(grouping: try theirs.order(Column("createdAt"), Column("userID")).fetchAll(db), by: \.visitID)
        let reported = try reported(db), hiddenPeople = try hiddenIDs(db)
        return visits.compactMap { visit in
            guard !reported.contains(visit.id), !hiddenPeople.contains(visit.userID), let author = profiles[visit.userID], let place = places[visit.placeID] else { return nil }
            var visit = visit
            let given = (reactions[visit.id] ?? []).filter { !hiddenPeople.contains($0.userID) }
            visit.reactions = given.map { Reaction(userID: $0.userID, kind: $0.kind, createdAt: $0.createdAt) }
            return FeedItem(
                visit: visit, author: author, place: place, isPawedByMe: given.contains { $0.userID == me && $0.kind == .paw },
                isWantedByMe: given.contains { $0.userID == me && $0.kind == .want }
            )
        }
    }

    /// Visits the user reported, which this phone no longer shows them.
    private static func reported(_ db: Database) throws -> Set<SharedVisit.ID> {
        try SharedVisit.ID.fetchSet(db, sql: "SELECT visitID FROM reportedVisit WHERE userID = (SELECT userID FROM signedIn)")
    }

    // MARK: - What friends did

    /// Paws and wants on the user's own visits, people who became friends, and
    /// what they did with plans, notes and replies, newest first.
    public func activity(limit: Int = 100) async throws -> [SocialActivity] {
        try await writer.read { db in try Self.activity(limit: limit, db) }
    }

    static func activity(limit: Int, _ db: Database) throws -> [SocialActivity] {
        guard let account = try SignedIn.fetchOne(db) else { return [] }
        let me = account.userID, seen = account.activitySeenAt ?? account.signedInAt
        let hiddenPeople = try hiddenIDs(db), muted = try mutedIDs(db)
        let profiles = Dictionary(uniqueKeysWithValues: try SocialProfile.fetchAll(db).filter { !hiddenPeople.contains($0.id) }.map { ($0.id, $0) })
        let mine = Dictionary(
            uniqueKeysWithValues: try items(try SharedVisit.filter(Column("userID") == me).fetchAll(db), me: me, db).map { ($0.id, $0) }
        )
        var all: [SocialActivity] = try StoredReaction.filter(Column("userID") != me).fetchAll(db).compactMap { given in
            guard let item = mine[given.visitID], let who = profiles[given.userID] else { return nil }
            return SocialActivity(
                id: "\(given.kind.rawValue).\(given.visitID.rawValue).\(given.userID.rawValue)", kind: given.kind == .paw ? .paw : .want, profile: who,
                visit: item, at: given.createdAt, isNew: given.createdAt > seen, isMuted: muted.contains(who.id)
            )
        }
        all += went(afterWanting: all, friendItems: try friendItems(db), seen: seen)
        for friendship in try Friendship.filter(Column("status") == Friendship.Status.accepted.rawValue).fetchAll(db) {
            guard let who = profiles[friendship.userID], let at = friendship.acceptedAt else { continue }
            // News only to the one who asked. The other said yes themselves.
            all.append(SocialActivity(
                id: "friend.\(who.id.rawValue)", kind: .friend, profile: who, visit: nil, at: at, isNew: friendship.isRequestedByMe && at > seen,
                isMuted: muted.contains(who.id)
            ))
        }
        if let scene = try TogetherScene(db) {
            let talked = Set(scene.together.replies.map(\.visitID))
            let items = Dictionary(
                uniqueKeysWithValues: try items(try SharedVisit.filter(keys: talked).fetchAll(db), me: me, db).map { ($0.id, $0) }
            )
            all += scene.activity(since: seen) { items[$0] }
        }
        return Array(all.sorted { ($1.at, $0.id) < ($0.at, $1.id) }.prefix(limit))
    }

    /// Friends who wanted to go where the user went, and then went: their
    /// first visit there, if it came after the wish. Said once for each place.
    /// Worked out here from what they shared, so a visit for "Only me" says nothing.
    private static func went(afterWanting activity: [SocialActivity], friendItems: [FeedItem], seen: Date) -> [SocialActivity] {
        let byFriend = Dictionary(grouping: friendItems, by: \.author.id)
        var said: Set<SharedVisit.ID> = []
        return activity.filter { $0.kind == .want }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }.compactMap { want in
            guard let place = want.visit.map(PlaceIdentity.init),
                  // Newest first, so the last one is their first time there.
                  let first = byFriend[want.profile.id]?.last(where: { PlaceIdentity($0).isSame(as: place) }),
                  first.visit.visitedAt > want.at, said.insert(first.id).inserted else { return nil }
            return SocialActivity(
                id: "went.\(first.id.rawValue)", kind: .went, profile: want.profile, visit: first, at: first.visit.visibleAt, isNew: first.visit.visibleAt > seen
            )
        }
    }

    // MARK: - A place

    /// Two references this close with the same name are one place, as the
    /// server says of a person's own manual places.
    static let samePlaceDistance: Double = 75

    /// Friends who have been to `place`: "you've both been here". Matched
    /// through the place's reference, so a starter place or an Apple place is
    /// the same one by its identifier, and any place by its name and spot.
    /// The journal's own name and spot are compared here, on the phone.
    public func companions(at place: Place) async throws -> [PlaceCompanion] {
        let visits = try await friendVisits(at: place)
        return Dictionary(grouping: visits, by: \.author.id).values
            .compactMap { theirs -> PlaceCompanion? in
                guard let newest = theirs.first else { return nil }
                return PlaceCompanion(
                    profile: newest.author, visitCount: theirs.count, lastVisitAt: newest.visit.visitedAt,
                    thumbPath: theirs.lazy.compactMap(\.visit.thumbPath).first
                )
            }
            .sorted { ($1.lastVisitAt, $0.profile.handle) < ($0.lastVisitAt, $1.profile.handle) }
    }

    // MARK: - People

    /// Accepted friends, by name.
    public func friends() async throws -> [SocialProfile] {
        try await writer.read { db in
            try SocialProfile.fetchAll(db, sql: """
                SELECT p.* FROM profile p JOIN friendship f ON f.userID = p.id
                WHERE f.status = 'accepted' ORDER BY p.displayName COLLATE NOCASE, p.handle
                """)
        }
    }

    public func requests() async throws -> FriendRequests {
        try await writer.read { db in
            let hiddenPeople = try Self.hiddenIDs(db)
            let profiles = Dictionary(
                uniqueKeysWithValues: try SocialProfile.fetchAll(db).filter { !hiddenPeople.contains($0.id) }.map { ($0.id, $0) }
            )
            let pending = try Friendship.filter(Column("status") == Friendship.Status.pending.rawValue)
                .order(Column("createdAt").desc, Column("userID"))
                .fetchAll(db)
            func requests(byMe: Bool) -> [FriendRequest] {
                pending.filter { $0.isRequestedByMe == byMe }.compactMap { friendship in
                    profiles[friendship.userID].map { FriendRequest(profile: $0, askedAt: friendship.createdAt) }
                }
            }
            return FriendRequests(incoming: requests(byMe: false), outgoing: requests(byMe: true))
        }
    }

    public func friendship(with id: SocialProfile.ID) async throws -> Friendship? {
        try await writer.read { db in try Friendship.fetchOne(db, key: id) }
    }

    /// A person this phone knows: a friend with their places and visits, or
    /// someone with a request open, who shows nothing yet.
    public func friendPage(_ id: SocialProfile.ID) async throws -> FriendPage? {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID, let profile = try SocialProfile.fetchOne(db, key: id) else { return nil }
            let visits = try Self.items(
                try SharedVisit.filter(Column("userID") == id && Column("hidden") == false).order(Column("visitedAt").desc, Column("id")).fetchAll(db),
                me: me, db
            )
            return FriendPage(profile: profile, friendship: try Friendship.fetchOne(db, key: id), places: FriendPlace.all(in: visits), visits: visits)
        }
    }

    /// The list last fetched for the "Blocked" screen, newest first.
    public func blocked() async throws -> [BlockedProfile] {
        try await writer.read { db in try BlockedProfile.order(Column("blockedAt").desc, Column("id")).fetchAll(db) }
    }

    // MARK: - Me

    public func myProfile() async throws -> MyProfile? {
        try await writer.read { db in
            guard let account = try SignedIn.fetchOne(db) else { return nil }
            return MyProfile(
                session: account.session,
                avatarPath: account.avatarPath,
                friendCount: try Friendship.filter(Column("status") == Friendship.Status.accepted.rawValue).fetchCount(db),
                sharedVisitCount: try Int.fetchOne(db, sql: """
                    SELECT COUNT(*) FROM (
                        SELECT id FROM sharedVisit WHERE userID = ? AND id NOT IN (SELECT remoteID FROM outbox WHERE removal = 1)
                        UNION
                        SELECT remoteID FROM outbox WHERE removal = 0 AND (refusedAt IS NULL OR sent IS NOT NULL)
                    )
                    """, arguments: [account.userID]) ?? 0,
                waitingCount: try OutboxRow.filter(Column("pendingSince") != nil && Column("refusedAt") == nil).fetchCount(db)
                    + PawRow.fetchCount(db) + TogetherRow.filter(Column("refusedAt") == nil).fetchCount(db)
                    + OwedRemoval.filter(Column("userID") == account.userID && Column("remoteID") != OwedRemoval.avatars).fetchCount(db)
                    + OwedChange.filter(Column("userID") == account.userID).fetchCount(db),
                sharingSince: account.sharingSince,
                about: account.about,
                isSuspended: account.isSuspended,
                isFindable: account.isFindable,
                hasRead: account.pulledAt != nil
            )
        }
    }

    /// What the Friends tab shows as its number.
    public func badge() async throws -> SocialBadge {
        try await writer.read { db in try Self.badge(activity: try Self.activity(limit: 100, db), db) }
    }

    /// The same for a screen that has just read `activity()`, which is most of the work.
    public func badge(activity: [SocialActivity]) async throws -> SocialBadge {
        try await writer.read { db in try Self.badge(activity: activity, db) }
    }

    private static func badge(activity: [SocialActivity], _ db: Database) throws -> SocialBadge {
        guard let account = try SignedIn.fetchOne(db) else { return SocialBadge() }
        return SocialBadge(
            requestCount: try Friendship
                .filter(Column("status") == Friendship.Status.pending.rawValue && Column("requestedByMe") == false)
                .filter(sql: "userID NOT IN (SELECT personID FROM hiddenPerson WHERE hiddenPerson.userID = (SELECT signedIn.userID FROM signedIn))")
                .fetchCount(db),
            newVisitCount: try newVisits(account, db).count,
            newActivityCount: activity.count(where: \.isTold)
        )
    }

    /// Friends' visits that turned visible since the feed was last looked at,
    /// the last one first: the very ones `SocialBadge.newVisitCount` counts.
    /// One that was sent late may be from long ago, and stand far down in the feed.
    public func newVisits() async throws -> [FeedItem] {
        try await writer.read { db in try SignedIn.fetchOne(db).map { try Self.newVisits($0, db) } ?? [] }
    }

    private static func newVisits(_ account: SignedIn, _ db: Database) throws -> [FeedItem] {
        try items(
            try SharedVisit.filter(Column("userID") != account.userID && Column("hidden") == false).filter(sql: isNotMuted)
                .filter(Column("visibleAt") > (account.feedSeenAt ?? account.signedInAt))
                .order(Column("visibleAt").desc, Column("id")).fetchAll(db),
            me: account.userID, db
        )
    }

    /// Whether one of the journal's visits is with friends, for its switch.
    public func shareStatus(of visitID: Visit.ID) async throws -> ShareStatus {
        try await writer.read { db in try Self.shareStatuses(db, of: visitID)[visitID] ?? .notShared }
    }

    /// The same for all of them at once. One that isn't in here is `.notShared`.
    public func shareStatuses() async throws -> [Visit.ID: ShareStatus] {
        try await writer.read { db in try Self.shareStatuses(db) }
    }

    /// Who sees one of the journal's visits now, and what is on its way. Also
    /// for one the server has from before and this phone hasn't looked at yet.
    public func shareState(of visitID: Visit.ID) async throws -> ShareState {
        try await writer.read { db in
            if let state = try Self.shareStates(db, of: visitID)[visitID] { return state }
            guard let account = try SignedIn.fetchOne(db), let copy = try Self.ownCopy(SocialPaths.remoteID(for: visitID), of: account.userID, db) else { return .none }
            let isSeen = !copy.isHidden && !account.isSuspended
            return ShareState(
                status: account.isSuspended ? .suspended : copy.isHidden ? .hidden : .shared,
                confirmed: isSeen ? (copy.audience ?? .friends).inJournal : .onlyMe, visibleAt: copy.visibleAt
            )
        }
    }

    /// The same for all of them at once. One that isn't in here nobody sees.
    public func shareStates() async throws -> [Visit.ID: ShareState] {
        try await writer.read { db in try Self.shareStates(db) }
    }

    private static func shareStates(_ db: Database, of only: Visit.ID? = nil) throws -> [Visit.ID: ShareState] {
        guard let account = try SignedIn.fetchOne(db) else { return [:] }
        let statuses = try shareStatuses(db, of: only)
        let copies = Dictionary(uniqueKeysWithValues: try SharedVisit.filter(Column("userID") == account.userID).fetchAll(db).map { ($0.id, $0) })
        let rows = try only.map { try OutboxRow.filter(key: $0).fetchAll(db) } ?? OutboxRow.fetchAll(db)
        return Dictionary(rows.map { row in
            let copy = copies[row.remoteID]
            // Confirmed, and not read back yet.
            let sent = row.sent.flatMap { $0.isDeleted ? nil : $0.audience }
            let isSeen = copy?.isHidden != true && !account.isSuspended
            let confirmed = isSeen ? (copy.map { $0.audience ?? .friends } ?? sent)?.inJournal ?? .onlyMe : .onlyMe
            let isOnItsWay = row.isPending && row.refusedAt == nil && row.changedAt == nil
            let wanted: Visit.Audience = row.removal ? .onlyMe : row.wanted.audience.inJournal
            return (row.visitID, ShareState(
                status: statuses[row.visitID] ?? .notShared, confirmed: confirmed, visibleAt: copy?.visibleAt,
                pending: isOnItsWay && wanted != confirmed ? wanted : nil
            ))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// - Parameter only: Just this one, or every visit there is anything to say about.
    private static func shareStatuses(_ db: Database, of only: Visit.ID? = nil) throws -> [Visit.ID: ShareStatus] {
        let isSuspended = try SignedIn.fetchOne(db)?.isSuspended == true
        let rows = try Row.fetchAll(db, sql: """
            SELECT o.visitID AS visitID, o.removal AS isRemoval, o.pendingSince IS NOT NULL AS isPending, o.refusedAt IS NOT NULL AS isRefused, coalesce(v.hidden, 0) AS isHidden
            FROM outbox o LEFT JOIN sharedVisit v ON v.id = o.remoteID
            WHERE ? IS NULL OR o.visitID = ?
            """, arguments: [only, only])
        var statuses: [Visit.ID: ShareStatus] = [:]
        for row in rows {
            let id: Visit.ID = row["visitID"]
            let isPending: Bool = row["isPending"], isRemoval: Bool = row["isRemoval"], isHidden: Bool = row["isHidden"], isRefused: Bool = row["isRefused"]
            let status: ShareStatus = if isRemoval {
                isPending ? .removing : .notShared
            } else if isSuspended {
                .suspended
            } else if isHidden {
                .hidden
            } else if isRefused {
                .refused
            } else {
                isPending ? .waiting : .shared
            }
            statuses[id] = status
        }
        return statuses
    }

    /// The user's own visits that friends see or soon will, those from another
    /// phone and those the server refused included.
    func sharedIDs() async throws -> Set<SharedVisit.ID> {
        try await writer.read { db in
            try SharedVisit.ID.fetchSet(db, sql: """
                SELECT id FROM sharedVisit
                WHERE userID = (SELECT userID FROM signedIn) AND id NOT IN (SELECT remoteID FROM outbox WHERE removal = 1)
                UNION
                SELECT remoteID FROM outbox WHERE removal = 0
                """)
        }
    }

    /// The journal's visit behind each one this phone shares or is about to.
    public func journalVisits() async throws -> [SharedVisit.ID: Visit.ID] {
        try await writer.read { db in
            Dictionary(try OutboxRow.fetchAll(db).filter { !$0.removal }.map { ($0.remoteID, $0.visitID) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The user's own visits that the server has and that are no visit of
    /// `journalVisits`: shared from another phone, or from a journal that was
    /// since erased. Sync leaves them alone, because one phone can't tell that
    /// another phone's visits are unwanted; `SocialSync.withdraw` takes one back.
    public func sharedElsewhere(than journalVisits: [Visit.ID]) async throws -> [SharedVisit] {
        let here = Set(journalVisits.map { SocialPaths.remoteID(for: $0) })
        return try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            let queued = Set(try OutboxRow.fetchAll(db).map(\.remoteID))
            return try SharedVisit.filter(Column("userID") == me).order(Column("visitedAt").desc, Column("id")).fetchAll(db)
                .filter { !here.contains($0.id) && !queued.contains($0.id) }
        }
    }

    /// Who gave a paw to one of the user's own visits, first paw first.
    public func paws(on visitID: Visit.ID) async throws -> [SocialProfile] {
        try await writer.read { db in
            try SocialProfile.fetchAll(db, sql: """
                SELECT p.* FROM reaction r
                JOIN outbox o ON o.remoteID = r.visitID
                JOIN profile p ON p.id = r.userID
                WHERE o.visitID = ? AND r.kind = 'paw'
                  AND r.userID NOT IN (SELECT personID FROM hiddenPerson WHERE hiddenPerson.userID = (SELECT signedIn.userID FROM signedIn))
                ORDER BY r.createdAt, r.userID
                """, arguments: [visitID])
        }
    }

    /// Everything stored, for comparing two stores in tests.
    func contents() async throws -> SocialContents {
        try await writer.read { db in
            SocialContents(
                profiles: try SocialProfile.order(Column("id")).fetchAll(db),
                friendships: try Friendship.order(Column("userID")).fetchAll(db),
                places: try SharedPlace.order(Column("id")).fetchAll(db),
                visits: try SharedVisit.order(Column("id")).fetchAll(db),
                reactions: try StoredReaction.order(Column("visitID"), Column("userID")).fetchAll(db),
                outbox: try OutboxRow.order(Column("visitID")).fetchAll(db),
                paws: try PawRow.order(Column("visitID")).fetchAll(db),
                owed: try OwedRemoval.order(Column("userID"), Column("remoteID")).fetchAll(db),
                owedChanges: try OwedChange.order(Column("number")).fetchAll(db).map(\.change),
                together: try Self.answer(db),
                waitingChanges: try TogetherRow.order(Column("number")).fetchAll(db).map(\.change),
                repliesSeen: try ReplySeen.fetchCount(db),
                isSignedIn: try SignedIn.fetchCount(db) > 0
            )
        }
    }
}

struct SocialContents: Equatable, Sendable {
    var profiles: [SocialProfile]
    var friendships: [Friendship]
    var places: [SharedPlace]
    var visits: [SharedVisit]
    var reactions: [StoredReaction]
    var outbox: [OutboxRow]
    var paws: [PawRow]
    /// What the server is still owed from sessions that ended.
    var owed: [OwedRemoval]
    var owedChanges: [TogetherChange]
    var together: Together?
    var waitingChanges: [TogetherChange]
    var repliesSeen: Int
    var isSignedIn: Bool

    /// Nothing at all, what is owed included.
    var isEmpty: Bool { hasNoSession && owed.isEmpty && owedChanges.isEmpty }

    /// Nothing of a session: no person, friend, visit or queue.
    var hasNoSession: Bool {
        profiles.isEmpty && friendships.isEmpty && places.isEmpty && visits.isEmpty && reactions.isEmpty && outbox.isEmpty && paws.isEmpty
            && together == nil && waitingChanges.isEmpty && repliesSeen == 0 && !isSignedIn
    }
}
