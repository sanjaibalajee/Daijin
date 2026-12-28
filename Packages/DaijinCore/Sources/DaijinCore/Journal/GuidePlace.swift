import Foundation

/// A place the user could put in a guide. What stands beside its name in one
/// comes from visits friends may see, and from no other.
public struct GuidePlace: Identifiable, Hashable, Sendable {
    public var place: Place
    /// `nil` only far from every town there is.
    public var town: Town?
    /// The part of town, where that is known.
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
    public static func all(visits: [Visit], places: [Place], catalogue: SeedCatalogue = .empty, atlas: TownAtlas = .empty) -> [GuidePlace] {
        let finder = AreaFinder(catalogue: catalogue, places: places)
        let byPlace = Dictionary(grouping: visits.filter { !$0.isDeleted && $0.placeID != nil }) { $0.placeID! }
        return places.compactMap { place -> GuidePlace? in
            guard !place.isClosed, let there = byPlace[place.id] else { return nil }
            let shared = there.filter { $0.audience == .friends }.sorted { $0.startedAt > $1.startedAt }
            return GuidePlace(
                // As the map has it: a launch city goes as far as its list of places does.
                place: place, town: place.city?.town ?? atlas.town(at: place.coordinate),
                // Only the launch cities are known by their parts. Elsewhere it is what the place says itself.
                area: finder.area(of: place) ?? AreaFinder.tidy(place.neighbourhood), visitCount: there.count, isPrivate: shared.isEmpty,
                usual: JournalStore.usual(in: shared), moment: shared.lazy.compactMap(\.moment).first
            )
        }
        .sorted { ($1.visitCount, $0.place.name, $0.id.rawValue) < ($0.visitCount, $1.place.name, $1.id.rawValue) }
    }
}

/// A town the user could make a guide of.
public struct GuideTown: Identifiable, Hashable, Sendable {
    public var town: Town
    /// The most visited first.
    public var places: [GuidePlace]
    /// The parts of it with enough places for a guide of their own, by name.
    public var areas: [String]

    public var id: Town.ID { town.id }

    /// Those with enough places, the one with most of them first.
    public static func all(of places: [GuidePlace]) -> [GuideTown] {
        Dictionary(grouping: places.filter { $0.town != nil }) { $0.town!.id }.values
            .filter { $0.count >= Guide.least }
            .map { places in
                let counts = Dictionary(places.compactMap(\.area).map { ($0, 1) }, uniquingKeysWith: +)
                return GuideTown(town: places[0].town!, places: places, areas: counts.filter { $0.value >= Guide.least }.keys.sorted())
            }
            .sorted { ($1.places.count, $0.town) < ($0.places.count, $1.town) }
    }
}

extension JournalStore {
    public func guidePlaces(
        catalogue: SeedCatalogue = .empty, atlas: TownAtlas = .empty, records: JournalRecords? = nil
    ) async throws -> [GuidePlace] {
        let records = try await known(records)
        return GuidePlace.all(visits: records.visits, places: records.places, catalogue: catalogue, atlas: atlas)
    }
}
