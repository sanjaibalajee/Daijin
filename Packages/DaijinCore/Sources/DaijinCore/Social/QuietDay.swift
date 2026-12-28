import Foundation

/// One thing friends shared earlier, for a day on which nothing new has come
/// for three days: a table the user shared, or a friend's place they haven't
/// been to.
///
/// Worked out on the phone and kept nowhere, so the feed, a notice and the
/// widget say the same. It stays the same all day, also when the user goes
/// there meanwhile, and gives way as soon as a friend shares something. Every
/// visit in it has long been visible to friends.
public struct QuietDay: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The user was at this table as well.
        case table
        /// Friends have been there and the user hasn't.
        case place
    }

    public var id: String
    public var kind: Kind
    /// Friends' visits there, newest first. At least one, and none of the user's.
    public var items: [FeedItem]

    /// The one to show: the newest with a picture.
    public var item: FeedItem { items.first { $0.visit.thumbPath != nil } ?? items[0] }

    /// So many days without anything new, counted back from the day's first moment.
    public static let days = 3
    /// Something doesn't come back for this many days while there is enough else.
    static let memory = 14

    /// - Parameters:
    ///   - friends: What friends shared, without anybody who is muted or
    ///     hidden and without what was reported: `SocialStore` leaves them out.
    ///   - mine: The user's own visits at a known place, whether shared or not.
    ///   - day: Any moment of the day. One ahead is answered as if nothing came until then.
    public static func find(friends: [FeedItem], mine: [SameTable.Seat], on day: Date, calendar: Calendar) -> QuietDay? {
        let friends = friends.filter { !$0.visit.isHidden }
        guard let newest = friends.map(\.visit.visibleAt).max(), let first = firstDay(after: newest, calendar) else { return nil }
        let today = calendar.startOfDay(for: day)
        guard let count = calendar.dateComponents([.day], from: first, to: today).day, count >= 0 else { return nil }

        // From the first quiet day on, each day as it was then: a place the
        // user went to since still had its day. So a day knows what the ones
        // before it had without anybody writing it down.
        let all = candidates(friends, mine)
        guard !all.isEmpty else { return nil }
        var before: [String?] = [], pick: Candidate?
        for offset in 0...count {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let open = all.filter { $0.from <= date && date <= $0.until }
            let resting = Set(before.suffix(max(1, min(open.count - 1, memory))).compactMap(\.self))
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let number = UInt64((parts.year ?? 0) * 372 + (parts.month ?? 0) * 31 + (parts.day ?? 0))
            pick = open.filter { !resting.contains($0.found.id) }.min { ($0.rank(number), $0.found.id) < ($1.rank(number), $1.found.id) }
            before.append(pick?.found.id)
        }
        return pick?.found
    }

    /// The first day that begins at least three days after `newest`.
    private static func firstDay(after newest: Date, _ calendar: Calendar) -> Date? {
        guard let end = calendar.date(byAdding: .day, value: days, to: newest) else { return nil }
        let start = calendar.startOfDay(for: end)
        return start >= end ? start : calendar.date(byAdding: .day, value: 1, to: start).map { calendar.startOfDay(for: $0) }
    }

    private struct Candidate {
        var found: QuietDay
        /// The days it can be shown on begin between these.
        var from = Date.distantPast
        var until = Date.distantFuture
        var seed: UInt64

        init(_ found: QuietDay) {
            self.found = found
            // The same on every launch, which Swift's own hash is not.
            seed = found.id.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        }

        /// Whoever is lowest has the day.
        func rank(_ day: UInt64) -> UInt64 {
            var mixed = seed &+ day &* 0x9E37_79B9_7F4A_7C15
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private static func candidates(_ friends: [FeedItem], _ mine: [SameTable.Seat]) -> [Candidate] {
        let byID = Dictionary(friends.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let own = Set(mine.map(\.id))
        let friends = friends.sorted { ($1.visit.visitedAt, $0.id.rawValue) < ($0.visit.visitedAt, $1.id.rawValue) }

        let seats = mine + friends.map(SameTable.Seat.init)
        let tables = SameTable.tables(among: seats, asOf: .distantFuture).compactMap { table -> Candidate? in
            guard let mySeat = table.seats.first(where: { own.contains($0.id) }) else { return nil }
            let theirs = table.seats.reversed().compactMap { byID[$0.id] }
            guard let last = theirs.last else { return nil }
            var candidate = Candidate(QuietDay(id: "table.\(last.id.rawValue)", kind: .table, items: theirs))
            // Not while the user may still be sitting there.
            candidate.from = mySeat.startedAt + 86_400
            return candidate
        }

        var been = PlaceIndex(), firstTime: [Int: Date] = [:]
        for seat in mine {
            let number = been.add(seat.place)
            firstTime[number] = min(firstTime[number] ?? .distantFuture, seat.startedAt)
        }
        var index = PlaceIndex(), groups: [Int: [FeedItem]] = [:], order: [Int] = []
        for item in friends {
            let number = index.add(PlaceIdentity(item))
            if groups[number] == nil { order.append(number) }
            groups[number, default: []].append(item)
        }
        let places = order.compactMap { number -> Candidate? in
            guard let here = groups[number], let newest = here.first else { return nil }
            var candidate = Candidate(QuietDay(id: "place.\(newest.id.rawValue)", kind: .place, items: here))
            candidate.until = here.lazy.compactMap { been.find(PlaceIdentity($0)) }.compactMap { firstTime[$0] }.min() ?? .distantFuture
            return candidate
        }
        return tables + places
    }
}

extension SocialStore {
    /// `QuietDay.find` with what friends shared, muted and hidden people left out.
    ///
    /// - Parameters:
    ///   - visits: The journal's own, whatever their audience. They are only compared.
    ///   - places: Where those were.
    public func quietDay(on day: Date, visits: [Visit], places: [Place], calendar: Calendar) async throws -> QuietDay? {
        let (me, friends) = try await writer.read { db in (try SignedIn.fetchOne(db)?.userID, try Self.friendItems(db)) }
        guard let me, !friends.isEmpty else { return nil }
        let known = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mine = visits.compactMap { visit -> SameTable.Seat? in
            guard !visit.isDeleted, let place = visit.placeID.flatMap({ known[$0] }) else { return nil }
            return SameTable.Seat(visit, at: place, by: me)
        }
        return QuietDay.find(friends: friends, mine: mine, on: day, calendar: calendar)
    }
}
