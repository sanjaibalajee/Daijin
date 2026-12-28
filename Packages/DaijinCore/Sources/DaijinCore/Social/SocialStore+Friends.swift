import Foundation
import GRDB

// What friends' visits already on this phone can do: be left out, stand on the
// map, and be found by their place. Nothing in here asks the server.

/// A place where friends have been and the user hasn't, for the map.
public struct FriendSpot: Identifiable, Hashable, Sendable {
    /// With the thumbnail of the newest photo and how often friends were there in all.
    public var place: FriendPlace
    /// Who, the one there last first.
    public var people: [SocialProfile]
    /// The journal's own row for this place, where it has one without a visit.
    public var known: Place?

    public var id: SharedPlace.ID { place.id }
}

extension SocialStore {
    // MARK: - Mute

    /// A friend stays a friend, and their visits leave the feed, the round,
    /// the map, the count of new ones and the notices. Nothing else they do is
    /// told either, but for a plan the user is on: that it moved, or was called
    /// off (`SocialActivity.isTold`). They are never told.
    /// The server hears of it only where it sends this phone's notices
    /// (`getsPushes`): it has to know whose to leave out.
    public func setMuted(_ isMuted: Bool, _ id: SocialProfile.ID, now: Date = .now) async throws {
        try await writer.write { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { throw SocialError.signedOut }
            if isMuted {
                // Only a friend has anything to leave out.
                guard try Friendship.fetchOne(db, key: id)?.status == .accepted else { throw SocialError.notFound }
                try db.execute(sql: "INSERT OR IGNORE INTO mutedFriend (userID, friendID, mutedAt) VALUES (?, ?, ?)", arguments: [me, id, now])
            } else {
                try db.execute(sql: "DELETE FROM mutedFriend WHERE userID = ? AND friendID = ?", arguments: [me, id])
            }
            try Self.mutesChanged(db)
        }
    }

    public func muted() async throws -> Set<SocialProfile.ID> {
        try await writer.read { db in try Self.mutedIDs(db) }
    }

    static func mutedIDs(_ db: Database) throws -> Set<SocialProfile.ID> {
        try SocialProfile.ID.fetchSet(db, sql: "SELECT friendID FROM mutedFriend WHERE userID = (SELECT userID FROM signedIn)")
    }

    /// For any query of `sharedVisit` that a muted friend's visits stay out
    /// of, and those of somebody who is hidden.
    static let isNotMuted = """
        sharedVisit.userID NOT IN (
            SELECT friendID FROM mutedFriend WHERE mutedFriend.userID = (SELECT signedIn.userID FROM signedIn)
            UNION SELECT personID FROM hiddenPerson WHERE hiddenPerson.userID = (SELECT signedIn.userID FROM signedIn)
        )
        """

    /// Whoever is no friend any more is not muted either: a new friendship starts fresh.
    static func dropOldMutes(me: SocialProfile.ID, _ db: Database) throws {
        try db.execute(sql: """
            DELETE FROM mutedFriend
            WHERE userID = ? AND friendID NOT IN (SELECT userID FROM friendship WHERE status = 'accepted')
            """, arguments: [me])
    }

    // MARK: - Friends' visits by place

    /// Every visit of a friend that may show outside their own page, newest first.
    static func friendItems(_ db: Database) throws -> [FeedItem] {
        guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
        return try items(
            try SharedVisit.filter(Column("userID") != me && Column("hidden") == false).filter(sql: isNotMuted)
                .order(Column("visitedAt").desc, Column("id")).fetchAll(db),
            me: me, db
        )
    }

    /// What friends shared of `place`, newest first.
    public func friendVisits(at place: Place) async throws -> [FeedItem] {
        let here = PlaceIdentity(place)
        return try await writer.read { db in try Self.friendItems(db).filter { PlaceIdentity($0).isSame(as: here) } }
    }

    /// Where friends have been and the user hasn't, the newest visit first.
    ///
    /// - Parameters:
    ///   - mine: Places the user's own pins stand for. Those win.
    ///   - known: Everything else in the journal, so a place keeps the identifier it has there.
    public func friendSpots(beyond mine: [Place], known: [Place] = []) async throws -> [FriendSpot] {
        let items = try await writer.read { db in try Self.friendItems(db) }
        var own = PlaceIndex(), journal = PlaceIndex(), rows: [Int: Place] = [:]
        for place in mine { _ = own.add(PlaceIdentity(place)) }
        for place in known {
            let number = journal.add(PlaceIdentity(place))
            rows[number] = rows[number] ?? place
        }
        var index = PlaceIndex(), groups: [Int: [FeedItem]] = [:], order: [Int] = []
        for item in items {
            let identity = PlaceIdentity(item)
            guard own.find(identity) == nil else { continue }
            let number = index.add(identity)
            if groups[number] == nil { order.append(number) }
            groups[number, default: []].append(item)
        }
        return order.compactMap { number in
            guard let here = groups[number], let newest = here.first else { return nil }
            // A listing says more than a name somebody typed.
            let named = here.first { $0.place.reference.provider != .manual } ?? newest
            return FriendSpot(
                place: FriendPlace(
                    place: named.place, visitCount: here.count, lastVisitAt: newest.visit.visitedAt,
                    thumbPath: here.lazy.compactMap(\.visit.thumbPath).first, label: here.lazy.compactMap(\.visit.placeLabel).first,
                    photoCoordinate: here.lazy.compactMap(\.visit.coordinate).first
                ),
                people: here.reduce(into: []) { all, item in if !all.contains(where: { $0.id == item.author.id }) { all.append(item.author) } },
                known: here.lazy.compactMap { journal.find(PlaceIdentity($0)) }.first.flatMap { rows[$0] }
            )
        }
    }

    // MARK: - Tables

    /// The user's own visits that friends can see by `now`. One being taken back isn't among them.
    public func ownVisibleVisits(asOf now: Date) async throws -> [FeedItem] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            return try Self.items(
                try SharedVisit.filter(Column("userID") == me && Column("hidden") == false && Column("visibleAt") <= now)
                    .filter(sql: "id NOT IN (SELECT remoteID FROM outbox WHERE removal = 1)")
                    .order(Column("visitedAt").desc, Column("id")).fetchAll(db),
                me: me, db
            )
        }
    }

    /// What friends shared from the table one of the user's own visits was at, newest first.
    public func table(of visit: Visit, at place: Place, asOf now: Date) async throws -> [FeedItem] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            let mine = SameTable.Seat(visit, at: place, by: me)
            let here = try Self.friendItems(db).filter { PlaceIdentity($0).isSame(as: mine.place) }
            let table = SameTable.tables(among: [mine] + here.map(SameTable.Seat.init), asOf: max(now, visit.startedAt))
                .first { $0.seats.contains { $0.id == mine.id } }
            let seated = Set(table?.seats.map(\.id) ?? [])
            return here.filter { seated.contains($0.id) && $0.visit.visibleAt <= now }
        }
    }

    // MARK: - Want to go

    /// Friends' visits the user said "want to go" to, whoever is muted.
    public func wantedVisits() async throws -> [FeedItem] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            return try Self.items(
                try SharedVisit.filter(Column("userID") != me)
                    .filter(sql: "id IN (SELECT visitID FROM reaction WHERE userID = ? AND kind = 'want')", arguments: [me])
                    .order(Column("visitedAt").desc, Column("id")).fetchAll(db),
                me: me, db
            )
        }
    }

    /// One visit this phone holds, a friend's or the user's own.
    public func item(_ id: SharedVisit.ID) async throws -> FeedItem? {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID, let visit = try SharedVisit.fetchOne(db, key: id) else { return nil }
            return try Self.items([visit], me: me, db).first
        }
    }
}
