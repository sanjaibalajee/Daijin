import Foundation

/// One stamp on the user's page of stamps: a place's, a season's or a town's.
/// The page and every count of it come from `all`.
public enum HeldStamp: Identifiable, Hashable, Sendable {
    /// A place and what it holds, shown as one stamp.
    public struct Stamped: Identifiable, Hashable, Sendable {
        public var place: Place
        /// Oldest first.
        public var stamps: [Stamp]
        public var visitCount: Int

        public var id: Place.ID { place.id }
        public var newest: Date { stamps.map(\.earnedAt).max() ?? .distantPast }
        public var isRegular: Bool { stamps.contains { $0.kind == .regular } }
    }

    case place(Stamped)
    case season(SeasonStamp)
    case town(TownPage)

    public var id: String {
        switch self {
        case .place(let item): "place.\(item.id.rawValue)"
        case .season(let stamp): "season.\(stamp.id)"
        case .town(let page): "town.\(page.id.rawValue)"
        }
    }

    public var earnedAt: Date {
        switch self {
        case .place(let item): item.newest
        case .season(let stamp): stamp.earnedAt
        case .town(let page): page.firstAt
        }
    }

    /// Every stamp held, newest first. Worked out from the visits each time, so
    /// a deleted visit takes its stamp along.
    public static func all(visits: [Visit], places: [Place], travels: Travels, calendar: Calendar) -> [HeldStamp] {
        let live = visits.filter { !$0.isDeleted }
        let byPlace = Dictionary(grouping: Stamp.stamps(from: live, calendar: calendar), by: \.placeID)
        let counts = Dictionary(live.compactMap(\.placeID).map { ($0, 1) }, uniquingKeysWith: +)
        let stamped = places.compactMap { place in
            byPlace[place.id].map { HeldStamp.place(Stamped(place: place, stamps: $0, visitCount: counts[place.id] ?? 0)) }
        }
        let seasons = SeasonStamp.stamps(from: live, places: places).map(HeldStamp.season)
        return (stamped + seasons + travels.towns.map(HeldStamp.town)).sorted { ($1.earnedAt, $0.id) < ($0.earnedAt, $1.id) }
    }
}

extension JournalStore {
    /// - Parameter travels: As `travels(atlas:homes:calendar:records:)` has them.
    public func heldStamps(travels: Travels, calendar: Calendar, records: JournalRecords? = nil) async throws -> [HeldStamp] {
        let records = try await known(records)
        return HeldStamp.all(visits: records.visits, places: records.places, travels: travels, calendar: calendar)
    }
}
