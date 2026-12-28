import Foundation
import GRDB

/// What kind of place it is. Decides its symbol and whether friends see a visit
/// there unless the user says otherwise.
public enum PlaceCategory: String, Codable, Sendable, CaseIterable {
    case cafe
    case restaurant
    case bakery
    case dessert
    case bar
    case brewery
    case other

    public var name: String {
        switch self {
        case .cafe: "Café"
        case .restaurant: "Restaurant"
        case .bakery: "Bakery"
        case .dessert: "Dessert"
        case .bar: "Bar"
        case .brewery: "Brewery"
        case .other: "Place"
        }
    }

    /// SF Symbol name, the outline form. Stored as text so the core stays free
    /// of UI frameworks.
    public var symbol: String {
        switch self {
        case .cafe: "cup.and.saucer"
        case .restaurant: "fork.knife"
        case .bakery: "storefront"
        case .dessert: "birthday.cake"
        case .bar: "wineglass"
        case .brewery: "mug"
        case .other: "mappin"
        }
    }

    /// Only a visit to a café, a restaurant, a bakery or a dessert place goes
    /// to friends without being asked. A bar, a brewery, and any place whose
    /// kind isn't known (a clinic and a friend's home are both "other") is
    /// "Only me" until the user changes it.
    public var sharesByDefault: Bool {
        switch self {
        case .cafe, .restaurant, .bakery, .dessert: true
        case .bar, .brewery, .other: false
        }
    }
}

/// Somewhere the user has been or wants to go. A starter place becomes one only
/// when it is visited or saved.
public struct Place: Identifiable, Hashable, Codable, Sendable {
    public typealias ID = RecordID<Place>

    /// Where the place was first found.
    public enum Origin: Hashable, Codable, Sendable {
        /// A starter place, by its identifier in the catalogue.
        case seed(String)
        /// Found through Apple Maps. Only `appleID` is kept from there.
        case apple
        /// Added by the user at the spot of a photo.
        case manual

        var kind: String {
            switch self {
            case .seed: "seed"
            case .apple: "apple"
            case .manual: "manual"
            }
        }

        var seedID: String? {
            if case .seed(let id) = self { id } else { nil }
        }

        init(kind: String, seedID: String?) {
            self = switch kind {
            case "seed": .seed(seedID ?? "")
            case "apple": .apple
            default: .manual
            }
        }

        private enum CodingKeys: String, CodingKey { case kind, seedID }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(kind: try container.decode(String.self, forKey: .kind), seedID: try container.decodeIfPresent(String.self, forKey: .seedID))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(seedID, forKey: .seedID)
        }
    }

    public let id: ID
    /// The user's own name for it, or the catalogue's.
    public var name: String
    public var coordinate: Coordinate
    public var neighbourhood: String?
    public var category: PlaceCategory
    public var city: City?
    public var origin: Origin
    /// Apple's place identifier, the one thing its terms let an app keep.
    public var appleID: String?
    public var createdAt: Date
    /// When the user said it has shut for good. Only `closePlace` and
    /// `reopenPlace` change it; keeping the place again leaves it as it is.
    public var closedAt: Date?

    public var isClosed: Bool { closedAt != nil }

    /// - Parameter city: Worked out from the coordinate when left out.
    public init(
        id: ID = .make(),
        name: String,
        coordinate: Coordinate,
        neighbourhood: String? = nil,
        category: PlaceCategory,
        city: City? = nil,
        origin: Origin,
        appleID: String? = nil,
        createdAt: Date,
        closedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.neighbourhood = neighbourhood
        self.category = category
        self.city = city ?? City.containing(coordinate)
        self.origin = origin
        self.appleID = appleID
        self.createdAt = createdAt
        self.closedAt = closedAt
    }
}

extension Place: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "place"

    public init(row: Row) throws {
        id = row["id"]
        name = row["name"]
        coordinate = Coordinate(latitude: row["latitude"], longitude: row["longitude"])
        neighbourhood = row["neighbourhood"]
        category = PlaceCategory(rawValue: row["category"]) ?? .other
        city = (row["city"] as String?).flatMap(City.init(rawValue:))
        origin = Origin(kind: row["origin"], seedID: row["seedID"])
        appleID = row["appleID"]
        createdAt = row["createdAt"]
        closedAt = row["closedAt"]
    }

    public func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["name"] = name
        container["latitude"] = coordinate.latitude
        container["longitude"] = coordinate.longitude
        container["neighbourhood"] = neighbourhood
        container["category"] = category.rawValue
        container["city"] = city?.rawValue
        container["origin"] = origin.kind
        container["seedID"] = origin.seedID
        container["appleID"] = appleID
        container["createdAt"] = createdAt
        container["closedAt"] = closedAt
    }
}
