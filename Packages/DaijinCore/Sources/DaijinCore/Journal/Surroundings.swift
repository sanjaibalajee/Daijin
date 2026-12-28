import Foundation

/// The town the user is around, for what proposes places: the cat's pick and
/// the ideas for a plan. Worked out on the iPhone and kept nowhere.
public enum Surroundings: Hashable, Sendable {
    /// A launch city, which has starter places.
    case city(City)
    /// Any other town, where there are only the user's own places and friends'.
    case town(Town)

    public var city: City? { if case .city(let city) = self { city } else { nil } }
    public var town: Town? { if case .town(let town) = self { town } else { nil } }

    /// - Parameter town: One the user picked, which may be a part of a larger one.
    public init(_ town: Town, atlas: TownAtlas) {
        self = town.city.map(Surroundings.city) ?? .town(atlas.around(town))
    }

    /// `nil` far from every town.
    public init?(at spot: Coordinate, atlas: TownAtlas) {
        if let city = City.containing(spot) {
            self = .city(city)
        } else if let town = atlas.town(at: spot) {
            self.init(town, atlas: atlas)
        } else {
            return nil
        }
    }

    /// Where the user is as far as anybody knows. `nil` when nothing says so:
    /// then nothing is proposed, rather than places of a city they aren't in.
    ///
    /// - Parameters:
    ///   - position: Where the iPhone is, if it may say. In no town, nothing else counts.
    ///   - last: The newest visit. For three days it says where the user is.
    ///   - homes: The towns they said they live in.
    ///   - chosen: The town picked for the map.
    public static func now(
        position: Coordinate?, last: LastVisit?, homes: [Town] = [], chosen: Town? = nil, at now: Date, atlas: TownAtlas
    ) -> Surroundings? {
        if let position { return Surroundings(at: position, atlas: atlas) }
        let lately = last.flatMap { last in last.place.city.map(Surroundings.city) ?? Surroundings(at: last.place.coordinate, atlas: atlas) }
        if let last, let lately, now.timeIntervalSince(last.visit.startedAt) < Whereabouts.reach { return lately }
        let homes = homes.map { Surroundings($0, atlas: atlas) }
        // Back from a trip by now, unless the last visit was in one of them.
        if let home = homes.first { return lately.flatMap { homes.contains($0) ? $0 : nil } ?? home }
        return lately ?? chosen.map { Surroundings($0, atlas: atlas) }
    }

    public func holds(_ spot: Coordinate, atlas: TownAtlas) -> Bool {
        switch self {
        case .city(let city): City.containing(spot) == city
        case .town(let town): City.containing(spot) == nil && atlas.town(at: spot)?.id == town.id
        }
    }

    /// The same for a place in a plan. One that says neither its city nor where it is counts nowhere.
    public func holds(_ spot: TogetherPlace, atlas: TownAtlas) -> Bool {
        if let city = spot.city { return self == .city(city) }
        return spot.coordinate.map { holds($0, atlas: atlas) } ?? false
    }
}
