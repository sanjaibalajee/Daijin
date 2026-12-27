import Foundation

/// A place the user could put in a guide. What stands beside its name in one
/// comes from visits friends may see, and from no other.
public struct GuidePlace: Identifiable, Hashable, Sendable {
    public var place: Place
    /// The part of town.
    public var area: String?
    /// All of them, for the order in the list.
    public var visitCount: Int
    /// The user keeps every visit there from friends, or from all but the close
    /// ones. It is in a guide only when they pick it themselves.
    public var isPrivate: Bool
    /// What the user most often has there, as `PlacePage.usual`.
    public var usual: [String]
    /// The newest photo.
    public var moment: Moment?

    public var id: Place.ID { place.id }

    /// The places visited, the most visited first. A guide is for going there,
    /// so none that shut.
    public static func all(visits: [Visit], places: [Place], catalogue: SeedCatalogue = .empty) -> [GuidePlace] {
        let finder = AreaFinder(catalogue: catalogue, places: places)
        let byPlace = Dictionary(grouping: visits.filter { !$0.isDeleted && $0.placeID != nil }) { $0.placeID! }
        return places.compactMap { place -> GuidePlace? in
            guard !place.isClosed, let there = byPlace[place.id] else { return nil }
            let shared = there.filter { $0.audience == .friends }.sorted { $0.startedAt > $1.startedAt }
            return GuidePlace(
                place: place, area: finder.area(of: place), visitCount: there.count, isPrivate: shared.isEmpty,
                usual: JournalStore.usual(in: shared), moment: shared.lazy.compactMap(\.moment).first
            )
        }
        .sorted { ($1.visitCount, $0.place.name, $0.id.rawValue) < ($0.visitCount, $1.place.name, $1.id.rawValue) }
    }
}

extension JournalStore {
    public func guidePlaces(catalogue: SeedCatalogue = .empty, records: JournalRecords? = nil) async throws -> [GuidePlace] {
        let records = try await known(records)
        return GuidePlace.all(visits: records.visits, places: records.places, catalogue: catalogue)
    }
}
