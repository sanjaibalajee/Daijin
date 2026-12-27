import Foundation

/// Says which part of town a place is in, where the place itself doesn't.
///
/// Every starter place names its area. A place the user added may have none, or
/// one of the numbered pieces a list cuts a big area into. Both are settled
/// here and nowhere else, so an area counts the same on every page.
public struct AreaFinder: Sendable {
    /// Metres to the nearest place whose area is known. An area is a kilometre
    /// or two across, so further off it would be a guess.
    public static let reach: Double = 1_000

    private struct Known: Sendable {
        var coordinate: Coordinate
        var city: City
        var area: String
    }

    private let known: [Known]

    /// - Parameter places: The user's own, whose areas are known spots too.
    public init(catalogue: SeedCatalogue, places: [Place] = []) {
        let starters = catalogue.places.compactMap { seed in
            Self.tidy(seed.neighbourhood).map { Known(coordinate: seed.coordinate, city: seed.city, area: $0) }
        }
        let own = places.compactMap { place in
            Self.tidy(place.neighbourhood).flatMap { area in place.city.map { Known(coordinate: place.coordinate, city: $0, area: area) } }
        }
        known = starters + own
    }

    /// The area's name, or `nil` outside the launch cities and too far from
    /// anything known.
    public func area(of place: Place) -> String? {
        guard let city = place.city else { return nil }
        if let own = Self.tidy(place.neighbourhood) { return own }
        return known.lazy
            .filter { $0.city == city }
            .map { (area: $0.area, distance: $0.coordinate.distance(to: place.coordinate)) }
            .filter { $0.distance <= Self.reach }
            .min { ($0.distance, $0.area) < ($1.distance, $1.area) }?.area
    }

    /// "Jayanagar 4th Block" and "JP Nagar 2nd Phase" are Jayanagar and JP
    /// Nagar to whoever eats there.
    static func tidy(_ name: String?) -> String? {
        var words = (name ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count >= 3 {
            let last = words[words.count - 1], before = words[words.count - 2]
            let isNumbered = pieces.contains(last.lowercased()) && before.first?.isNumber == true
                || pieces.contains(before.lowercased()) && last.first?.isNumber == true
            if isNumbered { words.removeLast(2) }
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private static let pieces: Set<String> = ["block", "phase", "stage", "sector"]
}

/// One part of a city: the places Daijin knows there and which of them the user
/// has been to. "Indiranagar, 4 of 14". Worked out every time and never stored,
/// so a deleted visit leaves it too. Not a score: nothing asks for all of them.
public struct Neighbourhood: Identifiable, Hashable, Sendable {
    public struct Spot: Identifiable, Hashable, Sendable {
        public var place: Place
        public var visitCount: Int
        public var lastVisitAt: Date?
        /// The newest photo taken there.
        public var moment: Moment?
        /// On the "want to go" list.
        public var isSaved: Bool

        public var id: Place.ID { place.id }
    }

    public var city: City
    /// `nil` for the user's places too far from any known area.
    public var name: String?
    /// Been to, last visited first; then saved; then the best known.
    public var spots: [Spot]

    public var id: String { "\(city.rawValue).\(name ?? "")" }
    public var visited: [Spot] { spots.filter { $0.visitCount > 0 } }
    /// The ones left to try.
    public var left: [Spot] { spots.filter { $0.visitCount == 0 } }
    public var visitedCount: Int { spots.count { $0.visitCount > 0 } }
    public var knownCount: Int { spots.count }
    public var visitCount: Int { spots.reduce(0) { $0 + $1.visitCount } }
    public var lastVisitAt: Date? { spots.compactMap(\.lastVisitAt).max() }
    public var moment: Moment? { spots.compactMap(\.moment).max { $0.takenAt < $1.takenAt } }

    /// How near an added place has to be to a starter of the same name to be
    /// that one: the same door under two names, in metres.
    private static let sameDoor: Double = 120
    private static let sameName = 0.85

    /// The areas of a city, those the user has been to first and the fullest of
    /// them on top; then the ones with most to try.
    ///
    /// - Parameters:
    ///   - places: The journal's places, of any city.
    ///   - visits: Its visits. Deleted ones count for nothing.
    ///   - saved: What is on the "want to go" list.
    public static func areas(
        of city: City, places: [Place], visits: [Visit], saved: Set<Place.ID>, catalogue: SeedCatalogue
    ) -> [Neighbourhood] {
        let finder = AreaFinder(catalogue: catalogue, places: places)
        let byPlace = Dictionary(grouping: visits.filter { !$0.isDeleted && $0.placeID != nil }) { $0.placeID! }
            .mapValues { $0.sorted { ($1.startedAt, $1.id.rawValue) < ($0.startedAt, $0.id.rawValue) } }
        // A place that is neither visited nor saved any more is nobody's.
        let own = places.filter { $0.city == city && (byPlace[$0.id] != nil || saved.contains($0.id) && !$0.isClosed) }
        let ownIDs = Set(own.map(\.id))
        // Been to, a place that shut still counts. Otherwise it is nothing to try.
        let shut = places.filter { $0.isClosed && !ownIDs.contains($0.id) }, shutIDs = Set(shut.map(\.id))
        let added = own.filter { $0.origin.seedID == nil }
        let starters = catalogue.places(in: city).filter { seed in
            !ownIDs.contains(seed.placeID) && !shutIDs.contains(seed.placeID) && !(added + shut).contains { isSame($0, seed) }
        }

        var fame: [Place.ID: Double] = [:]
        for seed in starters { fame[seed.placeID] = seed.score }
        let all = own.map { place in
            let here = byPlace[place.id] ?? []
            return Spot(
                place: place, visitCount: here.count, lastVisitAt: here.first?.startedAt, moment: here.lazy.compactMap(\.moment).first,
                isSaved: saved.contains(place.id)
            )
        } + starters.map { Spot(place: $0.place(now: .distantPast), visitCount: 0, isSaved: false) }

        return Dictionary(grouping: all) { finder.area(of: $0.place) }
            .map { name, spots in
                Neighbourhood(city: city, name: name, spots: spots.sorted { isBefore($0, $1, fame) })
            }
            .sorted(by: isBefore)
    }

    private static func isSame(_ place: Place, _ seed: SeedPlace) -> Bool {
        place.coordinate.distance(to: seed.coordinate) < sameDoor && PlaceMatcher.nameLikeness(place.name, to: seed.candidate) >= sameName
    }

    private static func isBefore(_ one: Spot, _ other: Spot, _ fame: [Place.ID: Double]) -> Bool {
        let last = (one.lastVisitAt ?? .distantPast, other.lastVisitAt ?? .distantPast)
        if last.0 != last.1 { return last.0 > last.1 }
        if one.isSaved != other.isSaved { return one.isSaved }
        let known = (fame[one.id] ?? 0, fame[other.id] ?? 0)
        if known.0 != known.1 { return known.0 > known.1 }
        return (one.place.name, one.id.rawValue) < (other.place.name, other.id.rawValue)
    }

    private static func isBefore(_ one: Neighbourhood, _ other: Neighbourhood) -> Bool {
        if one.visitedCount != other.visitedCount { return one.visitedCount > other.visitedCount }
        // Places in no area come after the areas they could be compared with.
        if (one.name == nil) != (other.name == nil) { return other.name == nil }
        let last = (one.lastVisitAt ?? .distantPast, other.lastVisitAt ?? .distantPast)
        if last.0 != last.1 { return last.0 > last.1 }
        if one.knownCount != other.knownCount { return one.knownCount > other.knownCount }
        return (one.name ?? "") < (other.name ?? "")
    }

    /// "First time in Indiranagar": the area's name when this visit is the only
    /// one there. Counted and not dated, as a stamp is, so an old payment that
    /// turns up today doesn't make a place new.
    public static func firstTime(by visitID: Visit.ID, among visits: [Visit], places: [Place], catalogue: SeedCatalogue) -> String? {
        let byID = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let visit = visits.first(where: { $0.id == visitID }), !visit.isDeleted, let place = visit.placeID.flatMap({ byID[$0] }) else { return nil }
        let finder = AreaFinder(catalogue: catalogue, places: places)
        guard let area = finder.area(of: place) else { return nil }
        let others = Set(visits.filter { $0.id != visitID && !$0.isDeleted }.compactMap(\.placeID))
        let wasThere = others.contains { id in byID[id].map { $0.city == place.city && finder.area(of: $0) == area } ?? false }
        return wasThere ? nil : area
    }
}

extension JournalStore {
    /// The areas of a city and how much of each the user has seen.
    public func neighbourhoods(of city: City, catalogue: SeedCatalogue, records: JournalRecords? = nil) async throws -> [Neighbourhood] {
        let records = try await known(records), saved = Set(try await savedPlaces().map(\.id))
        return Neighbourhood.areas(of: city, places: records.places, visits: records.visits, saved: saved, catalogue: catalogue)
    }

    /// For the page after a photo is kept: the area this visit was the first
    /// in, or `nil` when the user had been there before.
    public func areaFirstSeen(by visitID: Visit.ID, catalogue: SeedCatalogue) async throws -> String? {
        Neighbourhood.firstTime(by: visitID, among: try await visits(), places: try await places(), catalogue: catalogue)
    }
}
