import DaijinCore
import MapKit

/// Where a shared visit was, before this phone has put a name to it.
struct SharedSpot: Hashable, Identifiable {
    var id: String
    var reference: PlaceReference
    /// The catalogue's name, or the author's own.
    var name: String?
    /// The place's, or at an Apple place where the author's photo was taken.
    var coordinate: Coordinate?
    /// Apple's identifier. Name and spot are looked up from it on this phone.
    var appleID: String?
    /// Set for a place of the user's own journal.
    var own: Place?

    init(_ item: FeedItem) {
        self.init(item.place, name: item.placeName, coordinate: item.coordinate, appleID: item.applePlaceID)
    }

    init(_ friendPlace: FriendPlace) {
        self.init(friendPlace.place, name: friendPlace.name, coordinate: friendPlace.coordinate, appleID: friendPlace.applePlaceID)
    }

    /// A place in a plan, a note or someone's favourites.
    init(_ spot: TogetherPlace) {
        self.init(spot.place, name: spot.name, coordinate: spot.coordinate, appleID: spot.applePlaceID)
    }

    init(_ place: Place) {
        id = place.id.rawValue
        reference = PlaceReference(place)
        name = place.name
        coordinate = place.coordinate
        appleID = place.appleID
        own = place
    }

    private init(_ place: SharedPlace, name: String?, coordinate: Coordinate?, appleID: String?) {
        id = place.id.rawValue
        reference = place.reference
        self.name = name
        self.coordinate = coordinate
        self.appleID = appleID
    }
}

/// What Apple says one of its places is called and where it is. Kept in memory
/// for as long as the app runs, and never written down.
struct AppleAnswer: Equatable {
    var name: String?
    var coordinate: Coordinate
    var details: AppleDetails

    static func fetch(_ appleID: String) async -> AppleAnswer? {
        guard let identifier = MKMapItem.Identifier(rawValue: appleID),
              let item = try? await MKMapItemRequest(mapItemIdentifier: identifier).mapItem else { return nil }
        let spot = if #available(iOS 26, *) { item.location.coordinate } else { item.placemark.coordinate }
        return AppleAnswer(name: item.name, coordinate: Coordinate(spot), details: AppleDetails(item))
    }
}

/// What the screens print about a spot.
struct SpotFacts: Equatable {
    var name: String
    /// `false` while only the city is known, such as before Apple has answered.
    var isNamed = true
    var area: String?
    var category: PlaceCategory
    var coordinate: Coordinate?
}

extension SocialModel {
    func facts(_ spot: SharedSpot) -> SpotFacts {
        let seed = spot.reference.provider == .seed ? spot.reference.providerPlaceID.flatMap { app?.catalogue.place(id: $0) } : nil
        let apple = spot.appleID.flatMap { appleAnswers[$0] }
        let own = own(spot)
        let city = spot.reference.city.flatMap(City.init(rawValue:))?.name
        let kind = own?.category ?? seed?.category ?? spot.reference.placeCategory
        let name = apple?.name ?? spot.name ?? seed?.name ?? own?.name
        return SpotFacts(
            name: name ?? city.map { "A place in \($0)" } ?? "A place", isNamed: name != nil,
            area: own?.neighbourhood ?? seed?.neighbourhood ?? apple?.details.area ?? city,
            category: kind == .other ? apple?.details.category ?? .other : kind,
            coordinate: apple?.coordinate ?? spot.coordinate ?? seed?.coordinate
        )
    }

    /// The user's own place that a friend's spot is: the same listing, or the
    /// same name within a few steps.
    func own(_ spot: SharedSpot) -> Place? {
        if let own = spot.own { return own }
        return ownPlaces.first { place in
            if PlaceReference(place).isSameListing(as: spot.reference) { return true }
            guard let name = spot.name, let coordinate = spot.coordinate else { return false }
            return place.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                && place.coordinate.distance(to: coordinate) <= 75
        }
    }

    /// The identifier the map knows this spot by: one of the user's own places,
    /// or a starter place. `nil` for a place only the friend has.
    func mapID(of spot: SharedSpot) -> Place.ID? {
        if let own = own(spot) { return own.id }
        guard spot.reference.provider == .seed, let id = spot.reference.providerPlaceID else { return nil }
        return app?.catalogue.place(id: id)?.placeID
    }

    /// What goes on the user's list for this spot: a place they have, a starter
    /// place, or a new one.
    func keepable(_ spot: SharedSpot) -> Place? {
        if let own = own(spot) { return own }
        if spot.reference.provider == .seed, let id = spot.reference.providerPlaceID, let seed = app?.catalogue.place(id: id) { return seed.place(now: .now) }
        return place(for: spot)
    }

    /// The spot as a place of the user's own, for when they want to keep it.
    /// `nil` while nobody knows what it's called or where it is.
    func place(for spot: SharedSpot) -> Place? {
        let facts = facts(spot)
        guard facts.isNamed, let coordinate = facts.coordinate else { return nil }
        return spot.place(named: facts.name, at: coordinate, category: facts.category)
    }
}

extension SharedSpot {
    /// A place only friends have been to. It has the same identifier each time,
    /// so the map's pin and the place once it is kept are one.
    func place(named name: String, at coordinate: Coordinate, category: PlaceCategory) -> Place {
        let isApple = appleID != nil
        return Place(
            id: Place.ID(appleID.map { "apple.\($0)" } ?? "friend.\(id)"), name: name, coordinate: coordinate,
            category: isApple ? .other : category, origin: isApple ? .apple : .manual, appleID: appleID, createdAt: .now
        )
    }
}

extension FeedItem {
    /// The picture as every photo view takes it, named by its server path.
    var moment: Moment? {
        visit.photoPath.map {
            Moment(
                fileName: $0, thumbName: visit.thumbPath ?? $0, pixelWidth: 1_200, pixelHeight: 1_600, byteCount: 0, sha256: "",
                takenAt: visit.visitedAt
            )
        }
    }

    /// What its photo is marked with for the zoom transition.
    var photoID: Visit.ID { Visit.ID(visit.id.rawValue) }
}
