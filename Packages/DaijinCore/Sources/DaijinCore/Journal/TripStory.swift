import Foundation

/// A trip as its page tells it: day by day, what was had and who was there.
///
/// It holds no amount. What the trip cost is asked of the ledger with `visitIDs`.
public struct TripStory: Identifiable, Hashable, Sendable {
    public struct Entry: Identifiable, Hashable, Sendable {
        public var row: JournalRow
        /// Who was there, as the user calls them. Never uploaded.
        public var with: [String]

        public var id: Visit.ID { row.id }
    }

    public struct Day: Identifiable, Hashable, Sendable {
        public var date: Date
        /// The first day of the trip is 1.
        public var number: Int
        public var towns: [Town]
        /// Oldest first, as the day went.
        public var entries: [Entry]

        public var id: Date { date }
    }

    public var trip: Trip
    public var look: TripLook
    public var days: [Day]

    public var id: Trip.ID { trip.id }
    /// The user's own name for it, else its towns.
    public var name: String { look.name ?? trip.name }
    public var entries: [Entry] { days.flatMap(\.entries) }
    public var visitIDs: [Visit.ID] { entries.map(\.id) }
    /// Those with a photo, oldest first.
    public var photos: [JournalRow] { entries.map(\.row).filter { $0.visit.moment != nil } }

    /// The one the user chose, else the first that friends may see too, else the first.
    public var cover: JournalRow? {
        let photos = photos
        return photos.first { $0.id == look.cover } ?? photos.first { $0.visit.audience == .friends } ?? photos.first
    }

    /// Everybody named on the way, most often first.
    public var company: [String] {
        var seen: [String: (name: String, count: Int, order: Int)] = [:]
        for name in entries.flatMap(\.with) {
            let order = seen.count
            seen[Companion.key(of: name), default: (name, 0, order)].count += 1
        }
        return seen.values.sorted { ($1.count, $0.order) < ($0.count, $1.order) }.map(\.name)
    }

    /// The cover and a few more from along the way, evenly apart and each picture once.
    ///
    /// - Parameter onlyShared: For a picture to hand on: what is "Only me" stays
    ///   off it, unless it is the cover.
    public func highlights(_ most: Int, onlyShared: Bool = false) -> [JournalRow] {
        guard most > 0, let cover else { return [] }
        var seen: Set<String?> = [cover.visit.moment?.fileName]
        let rest = photos.filter { row in
            guard !onlyShared || row.visit.audience == .friends else { return false }
            return seen.insert(row.visit.moment?.fileName).inserted
        }
        let wanted = min(most - 1, rest.count)
        guard wanted > 1 else { return [cover] + rest.prefix(wanted) }
        return [cover] + (0..<wanted).map { rest[$0 * (rest.count - 1) / (wanted - 1)] }
    }
}

extension JournalStore {
    /// These trips with everything the journal knows of them, in the same order.
    public func stories(of trips: [Trip], records: JournalRecords? = nil) async throws -> [TripStory] {
        guard !trips.isEmpty else { return [] }
        let records = try await known(records)
        let places = records.placesByID
        let visits = Dictionary(records.visits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let names = try await companionNames(), looks = try await tripLooks(for: trips)
        return trips.map { trip in
            TripStory(trip: trip, look: looks[trip.id] ?? .none, days: trip.days.map { day in
                TripStory.Day(date: day.date, number: day.number, towns: day.towns, entries: day.stops.compactMap { stop in
                    guard let visit = visits[Visit.ID(stop.id)] else { return nil }
                    return .init(row: JournalRow(visit: visit, place: visit.placeID.flatMap { places[$0] }), with: names[visit.id] ?? [])
                })
            })
        }
    }

    /// Visits with their places, in the order asked for. One that is gone is left out.
    public func rows(of ids: [Visit.ID], records: JournalRecords? = nil) async throws -> [JournalRow] {
        let records = try await known(records)
        let places = records.placesByID
        let visits = Dictionary(records.visits.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { id in visits[id].map { visit in JournalRow(visit: visit, place: visit.placeID.flatMap { places[$0] }) } }
    }
}
