import Foundation

/// What tells one place from another on this phone, whoever wrote it down.
///
/// The same listing (a starter place, or one of Apple's) is the same place
/// under any name. Otherwise it takes the same name within a few steps, as the
/// server says of a person's own places. Worked out here and never sent.
public struct PlaceIdentity: Hashable, Sendable {
    /// The server's own identifier, for a place that came from there.
    var shared: SharedPlace.ID?
    /// "seed:che_0042" or "apple:I6E…".
    var listing: String?
    var nameKey: String?
    var coordinate: Coordinate?

    private init(_ reference: PlaceReference, shared: SharedPlace.ID?, name: String?, coordinate: Coordinate?) {
        self.shared = shared
        if reference.provider != .manual, let id = reference.providerPlaceID, !id.isEmpty { listing = "\(reference.provider.rawValue):\(id)" }
        nameKey = name.map(SocialPaths.nameKey).flatMap { $0.isEmpty ? nil : $0 }
        self.coordinate = coordinate
    }

    /// One of the journal's places. Its name and spot are only compared.
    public init(_ place: Place) {
        self.init(PlaceReference(place), shared: nil, name: place.name, coordinate: place.coordinate)
    }

    public init(_ item: FeedItem) {
        self.init(item.place.reference, shared: item.place.id, name: item.placeName, coordinate: item.coordinate)
    }

    public init(_ place: FriendPlace) {
        self.init(place.place.reference, shared: place.place.id, name: place.name, coordinate: place.coordinate)
    }

    public func isSame(as other: PlaceIdentity) -> Bool {
        if let shared, shared == other.shared { return true }
        if let listing, listing == other.listing { return true }
        guard let nameKey, nameKey == other.nameKey, let coordinate, let there = other.coordinate else { return false }
        return coordinate.distance(to: there) <= SocialStore.samePlaceDistance
    }
}

/// Finds the place that is the same as another one among many, without
/// comparing each with each.
struct PlaceIndex {
    private var known: [PlaceIdentity] = []
    private var byShared: [SharedPlace.ID: Int] = [:]
    private var byListing: [String: Int] = [:]
    private var byName: [String: [Int]] = [:]
    /// What each entry stands for: its own number, or the one it was joined to.
    private var group: [Int] = []
    private var seen: Set<PlaceIdentity> = []
    private(set) var groupCount = 0

    /// The group a place belongs to, if one is known.
    func find(_ place: PlaceIdentity) -> Int? {
        let hit = place.shared.flatMap { byShared[$0] } ?? place.listing.flatMap { byListing[$0] }
            ?? place.nameKey.flatMap { byName[$0] }?.first { known[$0].isSame(as: place) }
        return hit.map { group[$0] }
    }

    /// The same, making a group for a place seen for the first time.
    mutating func add(_ place: PlaceIdentity) -> Int {
        let found = find(place)
        // Already known in just this way: nothing new to remember.
        if let found, !seen.insert(place).inserted { return found }
        let number = found ?? groupCount
        if found == nil { groupCount += 1 }
        let index = known.count
        seen.insert(place)
        known.append(place)
        group.append(number)
        if let shared = place.shared, byShared[shared] == nil { byShared[shared] = index }
        if let listing = place.listing, byListing[listing] == nil { byListing[listing] = index }
        if let nameKey = place.nameKey { byName[nameKey, default: []].append(index) }
        return number
    }
}
