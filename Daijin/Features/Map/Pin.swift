import DaijinCore
import MapKit

/// One place as the map draws it.
struct Pin: Identifiable, Hashable {
    enum Kind: Hashable {
        /// Been there: its newest photo, or a hollow dot without one.
        case visited
        /// On the "want to go" list and not visited yet.
        case saved
        /// Friends have been there and the user hasn't. Quieter than the user's own.
        case friend
        /// A starter place the user has no history with. Yields to everything else.
        case starter
        /// Just found in search, and in no list yet.
        case found
        /// Shut for good: hollow and gray, whether or not the user has been there.
        case closed
    }

    var place: Place
    var kind: Kind
    var visitCount = 0
    var lastVisitAt: Date?
    /// The thumbnail of the newest photo taken there.
    var thumbName: String?
    /// How well known a starter place is, 0 to 100. Where two would overlap,
    /// the better known one is drawn.
    var fame: Double = 0
    /// The friends who went, by first name, the one there last first.
    var people: [String] = []
    /// `false` while only Apple knows what a friend's place is called.
    var isNamed = true

    var id: Place.ID { place.id }
    /// The user has been there. A friend's pin counts the friends' visits.
    var isVisited: Bool { kind != .friend && visitCount > 0 }

    init(_ pin: MapPin) {
        place = pin.place
        kind = switch pin.standing {
        case .visited: .visited
        case .saved: .saved
        case .closed: .closed
        }
        visitCount = pin.visitCount
        lastVisitAt = pin.lastVisitAt
        thumbName = pin.thumbName
    }

    init(_ place: Place, kind: Kind, fame: Double = 0) {
        self.place = place
        self.kind = place.isClosed ? .closed : kind
        self.fame = fame
    }

    init(_ place: Place, spot: FriendSpot, isNamed: Bool) {
        self.place = place
        kind = .friend
        visitCount = spot.place.visitCount
        lastVisitAt = spot.place.lastVisitAt
        thumbName = spot.place.thumbPath
        people = spot.people.map(\.firstName)
        self.isNamed = isNamed
    }

    private var visits: String { visitCount == 1 ? "1 visit" : "\(visitCount) visits" }

    /// What VoiceOver says: the name, how often, and where.
    var spoken: String {
        let what: String? = switch kind {
        case .visited: visits
        case .closed: visitCount == 0 ? "Closed" : "Closed, \(visits)"
        case .saved: "Want to go"
        case .friend: "\(people.formatted(.list(type: .and))) \(people.count == 1 ? "has" : "have") been here"
        case .starter, .found: place.category == .other ? nil : place.category.name
        }
        return [place.name, what, place.neighbourhood].compactMap { $0 }.joined(separator: ", ")
    }
}

/// How close the map is, which decides how much a pin says.
enum MapTier: Int, Comparable {
    /// The whole city: dots.
    case city
    /// A few neighbourhoods: round photos.
    case neighbourhood
    /// Streets: photos with a name.
    case street

    /// Metres of ground under one point of screen. 23 is about 9 km across an
    /// iPhone, 4.5 just under 2 km.
    init(metresPerPoint: Double) {
        self = metresPerPoint > 23 ? .city : metresPerPoint > 4.5 ? .neighbourhood : .street
    }

    static func < (lhs: MapTier, rhs: MapTier) -> Bool { lhs.rawValue < rhs.rawValue }
}

extension City {
    /// The middle of where people eat out, a little inland of the official
    /// centre, so the map opens on streets and not on the sea.
    var heart: CLLocationCoordinate2D {
        switch self {
        case .chennai: CLLocationCoordinate2D(latitude: 13.0400, longitude: 80.2440)
        case .bengaluru: CLLocationCoordinate2D(latitude: 12.9610, longitude: 77.6120)
        }
    }

    /// Metres across the screen when the map opens: close enough for round
    /// photos, wide enough for the middle of the city.
    static let openingWidth: CLLocationDistance = 7_400

    /// What search is limited to: the whole city with its suburbs.
    var searchRegion: MKCoordinateRegion {
        MKCoordinateRegion(center: centre.location, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
    }

    /// The city nearest to a point, if the point is anywhere near one.
    static func nearest(to coordinate: Coordinate, within metres: Double = 150_000) -> City? {
        allCases
            .map { (city: $0, distance: $0.centre.distance(to: coordinate)) }
            .filter { $0.distance <= metres }
            .min { $0.distance < $1.distance }?
            .city
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(_ location: CLLocationCoordinate2D) {
        self.init(latitude: location.latitude, longitude: location.longitude)
    }
}
