import Foundation

/// One starter place as the catalogue file describes it. Read-only: it enters
/// the journal as a `Place` when the user visits or saves it.
public struct SeedPlace: Identifiable, Hashable, Sendable {
    /// Stable across catalogue versions, such as "che_0042".
    public var id: String
    public var name: String
    /// Other names it goes by, among them what a bank may print.
    public var altNames: [String]
    public var category: PlaceCategory
    public var coordinate: Coordinate
    public var neighbourhood: String?
    public var brand: String?
    /// One of several branches, so its name alone never says which one.
    public var isChain: Bool
    public var city: City
    /// How well known it is. Higher is drawn first.
    public var score: Double
    /// Checked by hand.
    public var isCurated: Bool

    public init(
        id: String,
        name: String,
        altNames: [String] = [],
        category: PlaceCategory,
        coordinate: Coordinate,
        neighbourhood: String? = nil,
        brand: String? = nil,
        isChain: Bool = false,
        city: City,
        score: Double = 0,
        isCurated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.altNames = altNames
        self.category = category
        self.coordinate = coordinate
        self.neighbourhood = neighbourhood
        self.brand = brand
        self.isChain = isChain
        self.city = city
        self.score = score
        self.isCurated = isCurated
    }

    /// The identifier its `Place` always gets, so adding it twice adds it once.
    public var placeID: Place.ID { Place.ID("seed.\(id)") }

    /// The journal's own copy of this place.
    public func place(now: Date) -> Place {
        Place(
            id: placeID, name: name, coordinate: coordinate, neighbourhood: neighbourhood, category: category, city: city,
            origin: .seed(id), createdAt: now
        )
    }

    /// For `PlaceMatcher`, with every name it goes by.
    public var candidate: PlaceCandidate {
        PlaceCandidate(place(now: .distantPast), altNames: altNames + (brand.map { [$0] } ?? []), isChain: isChain)
    }
}

public enum SeedCatalogueError: Error, Equatable, Sendable {
    /// Written by a newer version of the tool than this app can read.
    case unsupportedSchema(Int)
}

/// The starter places of every launch city, built by `tools/places/` from open
/// data and shipped in the app as JSON. Never from Apple, Google or a food app.
public struct SeedCatalogue: Sendable {
    public static let schema = 1
    public static let empty = SeedCatalogue(places: [])

    public let places: [SeedPlace]
    private let indexByID: [String: Int]
    private let indicesByName: [String: [Int]]

    public init(places: [SeedPlace]) {
        var unique: [SeedPlace] = []
        var indexByID: [String: Int] = [:]
        // The same place listed twice is the first one.
        for place in places where indexByID[place.id] == nil {
            indexByID[place.id] = unique.count
            unique.append(place)
        }
        var indicesByName: [String: [Int]] = [:]
        for (index, place) in unique.enumerated() {
            for key in Set(([place.name] + place.altNames).map(Self.key)) where !key.isEmpty {
                indicesByName[key, default: []].append(index)
            }
        }
        self.places = unique
        self.indexByID = indexByID
        self.indicesByName = indicesByName
    }

    /// Reads one JSON file per city. Fields this version doesn't know are
    /// skipped, and a missing optional one is simply empty.
    public init(files: [Data]) throws {
        let decoder = JSONDecoder()
        self.init(places: try files.flatMap { data in
            let file = try decoder.decode(File.self, from: data)
            guard file.schema <= Self.schema else { throw SeedCatalogueError.unsupportedSchema(file.schema) }
            return file.places.map { $0.place(in: file.city) }
        })
    }

    // MARK: - Lookups

    public func place(id: String) -> SeedPlace? {
        indexByID[id].map { places[$0] }
    }

    /// The starter place a journal place was made from.
    public func place(for placeID: Place.ID) -> SeedPlace? {
        let prefix = "seed."
        return placeID.rawValue.hasPrefix(prefix) ? place(id: String(placeID.rawValue.dropFirst(prefix.count))) : nil
    }

    public func places(in city: City) -> [SeedPlace] {
        places.filter { $0.city == city }
    }

    /// Nearest first, within `radius` metres.
    public func nearest(to coordinate: Coordinate, within radius: Double, limit: Int = 20) -> [SeedPlace] {
        places
            .map { (place: $0, distance: $0.coordinate.distance(to: coordinate)) }
            .filter { $0.distance <= radius }
            .sorted { ($0.distance, $0.place.id) < ($1.distance, $1.place.id) }
            .prefix(limit)
            .map(\.place)
    }

    /// Places that go by this name once capitals, accents, "Pvt Ltd" and the
    /// like are set aside, the way a merchant's name is.
    public func places(named name: String) -> [SeedPlace] {
        (indicesByName[Self.key(name)] ?? []).map { places[$0] }
    }

    static func key(_ name: String) -> String {
        MerchantIdentity(name: name).key
    }

    // MARK: - File

    private struct File: Decodable {
        var schema: Int
        var city: City
        var places: [Entry]
    }

    private struct Entry: Decodable {
        var id: String
        var name: String
        var altNames: [String]?
        var category: String?
        var lat: Double
        var lon: Double
        var neighbourhood: String?
        var brand: String?
        var chain: Bool?
        var score: Double?
        var curated: Bool?

        func place(in city: City) -> SeedPlace {
            SeedPlace(
                id: id, name: name, altNames: altNames ?? [],
                // A kind this version has no symbol for is still a place.
                category: category.flatMap(PlaceCategory.init(rawValue:)) ?? .other,
                coordinate: Coordinate(latitude: lat, longitude: lon), neighbourhood: neighbourhood, brand: brand,
                isChain: chain ?? false, city: city, score: score ?? 0, isCurated: curated ?? false
            )
        }
    }
}
