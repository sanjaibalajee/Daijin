import DaijinCore
import MapKit

/// What was found around a photo.
struct PlaceFinding {
    /// Clear enough to take without asking.
    var winner: Place?
    /// Up to three, best first, when it isn't clear.
    var choices: [Place] = []
}

/// Places to eat and drink near a point that aren't in the app's own lists.
protocol NearbyPlaces {
    func places(around coordinate: Coordinate, within radius: Double) async -> [Place]
}

/// Nothing: for tests, which never reach Apple's servers.
struct NoNearbyPlaces: NearbyPlaces {
    func places(around coordinate: Coordinate, within radius: Double) async -> [Place] { [] }
}

/// Apple Maps' places to eat and drink around a point. Only a place's
/// identifier and its name go on from here. The coordinate is used to tell
/// near from far and is replaced by the user's own before anything is kept.
struct AppleNearbyPlaces: NearbyPlaces {
    private static let food = MKPointOfInterestFilter(including: [.cafe, .restaurant, .bakery, .brewery, .winery, .nightlife, .foodMarket])

    func places(around coordinate: Coordinate, within radius: Double) async -> [Place] {
        let request = MKLocalPointsOfInterestRequest(center: coordinate.location, radius: radius)
        request.pointOfInterestFilter = Self.food
        let search = MKLocalSearch(request: request)
        // The user is looking at their photo. Apple gets a moment, not more.
        let patience = Task {
            try? await Task.sleep(for: .milliseconds(2500))
            if !Task.isCancelled { search.cancel() }
        }
        defer { patience.cancel() }
        guard let items = try? await search.start().mapItems else { return [] }
        return items.compactMap { item in
            guard let name = item.name, !name.isEmpty, let appleID = item.identifier?.rawValue else { return nil }
            let where_: CLLocationCoordinate2D
            if #available(iOS 26, *) {
                where_ = item.location.coordinate
            } else {
                where_ = item.placemark.coordinate
            }
            return Place(
                id: Place.ID("apple.\(appleID)"), name: name, coordinate: Coordinate(where_), category: .other, origin: .apple,
                appleID: appleID, createdAt: .now
            )
        }
    }
}

/// Finds the place of a photo: the journal's own places, the starter places
/// nearby and Apple's, scored by `PlaceMatcher`.
enum PlaceFinder {
    /// - Parameters:
    ///   - fix: Where the shutter was pressed, or where Shortcuts said the tap was.
    ///   - shopKey: The shop the payment named, if a payment opened the camera.
    static func find(
        fix: PlaceMatcher.Fix?, shopKey: String?, journal: JournalStore, catalogue: SeedCatalogue, nearby: any NearbyPlaces
    ) async -> PlaceFinding {
        let fix = fix.flatMap { $0.isUsable ? $0 : nil }
        var candidates: [Place.ID: PlaceCandidate] = [:]
        for place in (try? await journal.places()) ?? [] {
            let seed = catalogue.place(for: place.id)
            candidates[place.id] = PlaceCandidate(place, altNames: seed?.altNames ?? [], isChain: seed?.isChain ?? false)
        }
        if let fix {
            let reach = max(300, 5 * fix.accuracy)
            for seed in catalogue.nearest(to: fix.coordinate, within: reach, limit: 40) where candidates[seed.placeID] == nil {
                candidates[seed.placeID] = seed.candidate
            }
            for place in await nearby.places(around: fix.coordinate, within: min(400, max(150, 2 * fix.accuracy))) where candidates[place.id] == nil {
                // The same door under Apple's name and under ours is one place: ours.
                let isKnown = candidates.values.contains { known in
                    known.place.coordinate.distance(to: place.coordinate) < 120 && PlaceMatcher.nameLikeness(place.name, to: known) >= 0.85
                }
                if !isKnown { candidates[place.id] = PlaceCandidate(place) }
            }
        } else if let shopKey, !shopKey.isEmpty {
            // Nothing says where the user is, so only the shop's name can.
            for seed in catalogue.places(named: shopKey) where candidates[seed.placeID] == nil {
                candidates[seed.placeID] = seed.candidate
            }
        }
        let remembered = (try? await journal.rememberedShops()) ?? [:]
        let match = PlaceMatcher.match(
            fix: fix, shopName: shopKey.flatMap { $0.isEmpty ? nil : $0 }, candidates: Array(candidates.values), remembered: remembered
        )
        switch match {
        case .winner(let id): return PlaceFinding(winner: candidates[id]?.place)
        case .choices(let ids): return PlaceFinding(choices: ids.compactMap { candidates[$0]?.place })
        case .none: return PlaceFinding()
        }
    }
}
