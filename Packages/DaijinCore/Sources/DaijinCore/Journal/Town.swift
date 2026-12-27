import Foundation

/// A town anywhere, as people call it: Chennai, Goa, Tokyo.
public struct Town: Identifiable, Hashable, Sendable, Comparable {
    public struct ID: RawRepresentable, Hashable, Codable, Sendable {
        public var rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
    }

    public var name: String
    /// Two letters, as ISO 3166 has them.
    public var country: String
    public var centre: Coordinate
    /// Metres around the centre that still count as the town. None for a part
    /// of a larger one that people name as their own, such as Noida: a visit
    /// there is in the larger one. See `TownAtlas.around`.
    public var reach: Double

    public init(name: String, country: String, centre: Coordinate, reach: Double) {
        self.name = name
        self.country = country
        self.centre = centre
        self.reach = reach
    }

    /// The same after an update of the list that moves its centre a little.
    public var id: ID { ID("\(country)/\(name)") }

    /// The launch city it is, which has starter places.
    public var city: City? { country == "IN" ? City.allCases.first { $0.name == name } : nil }

    public static func < (one: Town, other: Town) -> Bool { (one.name, one.country) < (other.name, other.country) }
}

extension City {
    /// The same city as a town, for a visit that says no more than its city.
    public var town: Town { Town(name: name, country: "IN", centre: centre, reach: radius) }
}

/// The towns of the world, from a file the app brings along. Nobody is asked
/// where the user was, and it works without a connection.
public struct TownAtlas: Sendable {
    /// Farther from every town than this is in none.
    static let farthest = 100_000.0

    private struct Cell: Hashable {
        var latitude: Int
        var longitude: Int
    }

    public let towns: [Town]
    private let byID: [Town.ID: Town]
    /// Those with a reach, by whole degree, about 110 km a side.
    private let cells: [Cell: [Int]]
    /// Wider than a cell: looked at every time. There are a handful.
    private let wide: [Int]

    /// Knows only the launch cities.
    public static let empty = TownAtlas(towns: City.allCases.map(\.town))

    public init(towns: [Town]) {
        self.towns = towns
        byID = Dictionary(towns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cells = Dictionary(grouping: towns.indices.filter { towns[$0].reach > 0 && towns[$0].reach <= Self.farthest }) { Self.cell(towns[$0].centre) }
        wide = towns.indices.filter { towns[$0].reach > Self.farthest }
    }

    /// One town a line: name, country, latitude, longitude, kilometres. A line
    /// that isn't one is skipped.
    public init(table: Data) {
        self.init(towns: String(decoding: table, as: UTF8.self).split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 5, !parts[0].isEmpty, parts[1].count == 2,
                  let latitude = Double(parts[2]), let longitude = Double(parts[3]), let kilometres = Double(parts[4]) else { return nil }
            return Town(
                name: String(parts[0]), country: String(parts[1]), centre: Coordinate(latitude: latitude, longitude: longitude), reach: kilometres * 1_000
            )
        })
    }

    public func town(_ id: Town.ID) -> Town? { byID[id] }

    /// The town that visits to this one are in: itself, or the larger one that
    /// it is a part of. The one to compare with `town(at:)`.
    public func around(_ town: Town) -> Town { town.reach > 0 ? town : self.town(at: town.centre) ?? town }

    /// The town a point is in: the widest one that holds it, so an airport is
    /// its city's; otherwise the nearest one.
    public func town(at point: Coordinate) -> Town? {
        guard point.latitude.isFinite, point.longitude.isFinite, abs(point.latitude) <= 90, abs(point.longitude) <= 180 else { return nil }
        let middle = Self.cell(point)
        // Degrees of longitude grow short towards the poles.
        let across = min(6, Int((1 / max(0.17, cos(point.latitude * .pi / 180))).rounded(.up)))
        var near: [(town: Town, distance: Double)] = []
        for latitude in (middle.latitude - 1)...(middle.latitude + 1) {
            for step in -across...across {
                // Around the date line.
                let longitude = (middle.longitude + step + 540) % 360 - 180
                for index in cells[Cell(latitude: latitude, longitude: longitude)] ?? [] {
                    near.append((towns[index], towns[index].centre.distance(to: point)))
                }
            }
        }
        for index in wide { near.append((towns[index], towns[index].centre.distance(to: point))) }

        let holding = near.filter { $0.distance <= $0.town.reach }
        if let best = holding.min(by: { ($1.town.reach, $0.distance, $0.town) < ($0.town.reach, $1.distance, $1.town) }) { return best.town }
        return near.filter { $0.distance <= Self.farthest }.min { ($0.distance, $0.town) < ($1.distance, $1.town) }?.town
    }

    private static func cell(_ point: Coordinate) -> Cell {
        Cell(latitude: Int(point.latitude.rounded(.down)), longitude: (Int(point.longitude.rounded(.down)) + 540) % 360 - 180)
    }
}
