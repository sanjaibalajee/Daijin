import Foundation
import GRDB

/// What somebody shared, told as a journal: by month, the newest first, with
/// the days they were away as one chapter in the month they came back.
public struct FriendJournal: Hashable, Sendable {
    public enum Chapter: Identifiable, Hashable, Sendable {
        /// Days at home, newest first.
        case days([FeedItem])
        /// Days away, in the order they went.
        case trip(Trip, [FeedItem])

        public var id: String {
            switch self {
            case .days(let items): "days.\(items.first?.id.rawValue ?? "")"
            case .trip(let trip, _): "trip.\(trip.id)"
            }
        }
    }

    public struct Month: Identifiable, Hashable, Sendable {
        public var start: Date
        public var chapters: [Chapter]

        public var id: Date { start }
    }

    public var months: [Month]

    public init(visits: [FeedItem], trips: [Trip], calendar: Calendar) {
        var tripOf: [String: Int] = [:]
        for (index, trip) in trips.enumerated() { for stop in trip.stops { tripOf[stop.id] = index } }
        let newestFirst = visits.sorted { ($1.visit.visitedAt, $0.id.rawValue) < ($0.visit.visitedAt, $1.id.rawValue) }
        let away = Dictionary(grouping: newestFirst.filter { tripOf[$0.id.rawValue] != nil }) { tripOf[$0.id.rawValue] ?? 0 }

        var months: [Month] = [], told: Set<Int> = []
        for item in newestFirst {
            let index = tripOf[item.id.rawValue]
            // Its trip was told where its last day was.
            if let index, !told.insert(index).inserted { continue }
            let start = calendar.dateInterval(of: .month, for: item.visit.visitedAt)?.start ?? item.visit.visitedAt
            if months.last?.start != start { months.append(Month(start: start, chapters: [])) }
            let last = months.count - 1
            if let index {
                months[last].chapters.append(.trip(trips[index], (away[index] ?? []).reversed()))
            } else if case .days(let before)? = months[last].chapters.last {
                months[last].chapters[months[last].chapters.count - 1] = .days(before + [item])
            } else {
                months[last].chapters.append(.days([item]))
            }
        }
        self.months = months
    }
}

extension FeedGroup {
    /// Every table two people sat at together, newest first, each with the
    /// friend's photos before the user's own.
    public static func shared(_ theirs: [FeedItem], with mine: [FeedItem], asOf now: Date) -> [FeedGroup] {
        let byID = Dictionary((theirs + mine).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), own = Set(mine.map(\.id))
        return SameTable.tables(among: (theirs + mine).map(SameTable.Seat.init), asOf: now)
            .map { table in table.seats.reversed().compactMap { byID[$0.id] } }
            .map { seats in FeedGroup(items: seats.filter { !own.contains($0.id) } + seats.filter { own.contains($0.id) }) }
            .sorted { ($1.items[0].visit.visitedAt, $0.id.rawValue) < ($0.items[0].visit.visitedAt, $1.id.rawValue) }
    }
}

extension FriendPlace {
    /// The places of some visits, the one visited last first.
    ///
    /// - Parameter visits: Newest first.
    static func all(in visits: [FeedItem]) -> [FriendPlace] {
        Dictionary(grouping: visits, by: \.place.id).values
            .compactMap { here -> FriendPlace? in
                guard let newest = here.first else { return nil }
                return FriendPlace(
                    place: newest.place, visitCount: here.count, lastVisitAt: newest.visit.visitedAt,
                    thumbPath: here.lazy.compactMap(\.visit.thumbPath).first, label: here.lazy.compactMap(\.visit.placeLabel).first,
                    photoCoordinate: here.lazy.compactMap(\.visit.coordinate).first
                )
            }
            .sorted { ($1.lastVisitAt, $0.place.id.rawValue) < ($0.lastVisitAt, $1.place.id.rawValue) }
    }
}

extension SocialStore {
    /// The user's own page as a friend sees it by `now`: nothing that still
    /// waits, was hidden, or is being taken back.
    public func ownPage(asOf now: Date) async throws -> FriendPage? {
        guard let me = try await myProfile() else { return nil }
        let visits = try await ownVisibleVisits(asOf: now), session = me.session
        let profile = SocialProfile(id: session.userID, handle: session.handle ?? "", displayName: session.displayName ?? "", avatarPath: me.avatarPath)
        return FriendPage(profile: profile, friendship: nil, places: FriendPlace.all(in: visits), visits: visits)
    }

    /// Everything friends shared that this phone holds, a muted friend's too:
    /// who looks for something has asked for it.
    public func sharedByFriends() async throws -> [FeedItem] {
        try await writer.read { db in
            guard let me = try SignedIn.fetchOne(db)?.userID else { return [] }
            return try Self.items(
                try SharedVisit.filter(Column("userID") != me && Column("hidden") == false).order(Column("visitedAt").desc, Column("id")).fetchAll(db),
                me: me, db
            )
        }
    }

    /// When each friend's newest visit was. Whoever isn't in it has shared none.
    public func lastShared() async throws -> [SocialProfile.ID: Date] {
        let items = try await sharedByFriends()
        return Dictionary(items.map { ($0.author.id, $0.visit.visitedAt) }, uniquingKeysWith: max)
    }
}
