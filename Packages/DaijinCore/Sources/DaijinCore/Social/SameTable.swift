import Foundation

/// Two or more people's visits to one place, begun within three hours of each
/// other: most likely one table, and shown as one.
///
/// Worked out on the phone from visits it already holds, and told to nobody. A
/// visit whose two hours aren't over takes no part, so a table never gives
/// away that somebody is out right now.
public struct SameTable: Hashable, Sendable {
    /// One visit, as far as this has to know it.
    public struct Seat: Identifiable, Hashable, Sendable {
        /// The visit as friends know it, which is the same for the journal's own.
        public var id: SharedVisit.ID
        public var person: SocialProfile.ID
        public var place: PlaceIdentity
        public var startedAt: Date
        public var visibleAt: Date

        public init(_ item: FeedItem) {
            id = item.id
            person = item.visit.userID
            place = PlaceIdentity(item)
            startedAt = item.visit.visitedAt
            visibleAt = item.visit.visibleAt
        }

        /// One of the user's own, straight from the journal. They know of it already.
        public init(_ visit: Visit, at place: Place, by me: SocialProfile.ID) {
            id = SocialPaths.remoteID(for: visit.id)
            person = me
            self.place = PlaceIdentity(place)
            startedAt = visit.startedAt
            visibleAt = visit.startedAt
        }
    }

    /// The first and the last of a table began no further apart than this.
    public static let span: TimeInterval = 3 * 3600

    /// In the order they began.
    public var seats: [Seat]

    /// Every table among these visits. A visit is at one table at most, and
    /// one person alone is none, however often they were there.
    public static func tables(among seats: [Seat], asOf now: Date) -> [SameTable] {
        var index = PlaceIndex(), known: Set<SharedVisit.ID> = []
        var byPlace: [Int: [Seat]] = [:]
        for seat in seats.sorted(by: { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) })
        where seat.visibleAt <= now && known.insert(seat.id).inserted {
            byPlace[index.add(seat.place), default: []].append(seat)
        }
        return byPlace.keys.sorted().flatMap { split(byPlace[$0] ?? []) }
            .filter { Set($0.map(\.person)).count > 1 }
            .map(SameTable.init)
    }

    /// Cuts a day at one place where the pause is longest, until everyone in a
    /// part came within the span. So breakfast doesn't take a guest from lunch.
    private static func split(_ seats: [Seat]) -> [[Seat]] {
        guard let first = seats.first, let last = seats.last, last.startedAt.timeIntervalSince(first.startedAt) > span else { return [seats] }
        var cut = 1, longest: TimeInterval = -1
        for next in 1..<seats.count {
            let pause = seats[next].startedAt.timeIntervalSince(seats[next - 1].startedAt)
            if pause > longest { (cut, longest) = (next, pause) }
        }
        return split(Array(seats[..<cut])) + split(Array(seats[cut...]))
    }
}

/// What the feed shows as one thing: a friend's visit, or a table.
public struct FeedGroup: Identifiable, Hashable, Sendable {
    /// Friends' visits first, newest first, then the user's own.
    public var items: [FeedItem]

    /// The newest visit of a friend.
    public var id: SharedVisit.ID { items[0].id }
    public var isTable: Bool { items.count > 1 }
}

/// One week of the feed, with each table once.
public struct FeedGroupWeek: Identifiable, Hashable, Sendable {
    public var interval: DateInterval
    public var groups: [FeedGroup]

    public var id: Date { interval.start }

    /// Only what has a visit like this in it, or `nil` for a week without one. A table stays whole.
    public func keeping(_ isWanted: (FeedItem) -> Bool) -> FeedGroupWeek? {
        let kept = groups.filter { $0.items.contains(where: isWanted) }
        return kept.isEmpty ? nil : FeedGroupWeek(interval: interval, groups: kept)
    }

    /// Puts the visits of a table together, where its newest one was.
    ///
    /// - Parameter mine: The user's own visits as friends see them. Alone they
    ///   are not in the feed; at a table with a friend they are.
    public static func arrange(_ weeks: [FeedWeek], with mine: [FeedItem], asOf now: Date) -> [FeedGroupWeek] {
        let friends = weeks.flatMap(\.items)
        let byID = Dictionary((friends + mine).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let own = Set(mine.map(\.id))
        var table: [SharedVisit.ID: Int] = [:]
        let tables = SameTable.tables(among: (friends + mine).map(SameTable.Seat.init), asOf: now)
        for (number, one) in tables.enumerated() { for seat in one.seats { table[seat.id] = number } }

        var placed: Set<Int> = []
        return weeks.compactMap { week in
            let groups = week.items.compactMap { item -> FeedGroup? in
                guard let number = table[item.id] else { return FeedGroup(items: [item]) }
                guard placed.insert(number).inserted else { return nil }
                let newestFirst = tables[number].seats.reversed().compactMap { byID[$0.id] }
                return FeedGroup(items: newestFirst.filter { !own.contains($0.id) } + newestFirst.filter { own.contains($0.id) })
            }
            return groups.isEmpty ? nil : FeedGroupWeek(interval: week.interval, groups: groups)
        }
    }
}
