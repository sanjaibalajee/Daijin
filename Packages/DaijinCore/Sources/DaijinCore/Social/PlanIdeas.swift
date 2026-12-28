import Foundation

/// A place to propose, and why.
public struct PlanIdea: Identifiable, Hashable, Sendable {
    /// Best first.
    public enum Reason: Int, Comparable, Sendable {
        /// The user wants to go, and so does one of them.
        case bothWant
        /// One of them has been more than once.
        case theyKeepGoingBack
        /// Somebody wants to go, and none of them has been.
        case newToAll
        case youKeepGoingBack

        public static func < (one: Reason, other: Reason) -> Bool { one.rawValue < other.rawValue }
    }

    public var spot: TogetherPlace
    public var reason: Reason
    /// Those of the chosen friends the reason is about, by name. Empty for
    /// `youKeepGoingBack`, and for `newToAll` when only the user wants to go.
    public var friends: [SocialProfile]
    /// The user's own place, when it is one.
    public var own: Place?

    public var id: SharedPlace.ID { spot.place.id }
}

/// One of the journal's places with what the user did there.
public struct OwnPlace: Hashable, Sendable {
    public var place: Place
    public var visitCount: Int
    public var isWanted: Bool
    public var lastVisitAt: Date?
    /// Where the user's newest photo there was taken, of those friends may see.
    public var photoSpot: Coordinate?

    public init(place: Place, visitCount: Int = 0, isWanted: Bool = false, lastVisitAt: Date? = nil, photoSpot: Coordinate? = nil) {
        self.place = place
        self.visitCount = visitCount
        self.isWanted = isWanted
        self.lastVisitAt = lastVisitAt
        self.photoSpot = photoSpot
    }

    /// As the wire tells it: at an Apple place its identifier and the user's own photo's spot.
    public var spot: TogetherPlace { TogetherPlace(place, photoSpot: photoSpot) }

    /// Everything the journal knows, put together by place.
    public static func all(places: [Place], visits: [Visit], saved: [Place]) -> [OwnPlace] {
        let wanted = Set(saved.map(\.id))
        let here = Dictionary(grouping: visits.filter { !$0.isDeleted && $0.placeID != nil }, by: \.placeID)
        return places.map { place in
            let visits = (here[place.id] ?? []).sorted { $0.startedAt > $1.startedAt }
            return OwnPlace(
                place: place, visitCount: visits.count, isWanted: wanted.contains(place.id), lastVisitAt: visits.first?.startedAt,
                photoSpot: visits.lazy.compactMap { visit in
                    SharePolicy.audience(of: visit, at: place) == .onlyMe ? nil : visit.moment.flatMap { SharePolicy.spot(of: $0, at: place) }
                }.first
            )
        }
    }
}

/// Somewhere a friend has been, or said they want to go.
struct ToldPlace: Hashable, Sendable {
    var spot: TogetherPlace
    var friend: SocialProfile
    var isWant: Bool
    var at: Date
}

/// Where to go together, worked out on the phone from what friends already
/// share and from the user's own journal. Nothing of it is sent until the user
/// picks a place.
public enum PlanIdeas {
    public static let most = 6

    static func best(for friends: Set<SocialProfile.ID>, told: [ToldPlace], own: [OwnPlace], in city: City? = nil) -> [PlanIdea] {
        best(for: friends, told: told, own: own) { spot, place in city.map { (place?.city ?? spot.city) == $0 } ?? true }
    }

    /// Only where the user is around, in any town.
    static func best(
        for friends: Set<SocialProfile.ID>, told: [ToldPlace], own: [OwnPlace], around here: Surroundings, atlas: TownAtlas
    ) -> [PlanIdea] {
        best(for: friends, told: told, own: own) { spot, place in
            // The journal knows where its own places are, also Apple's.
            guard let place else { return here.holds(spot, atlas: atlas) }
            return place.city.map { here == .city($0) } ?? here.holds(place.coordinate, atlas: atlas)
        }
    }

    private static func best(
        for friends: Set<SocialProfile.ID>, told: [ToldPlace], own: [OwnPlace], where isHere: (TogetherPlace, Place?) -> Bool
    ) -> [PlanIdea] {
        struct Candidate {
            var spot: TogetherPlace
            var own: OwnPlace?
            var wantedBy: [SocialProfile.ID: SocialProfile] = [:]
            var visitedBy: [SocialProfile.ID: (profile: SocialProfile, count: Int)] = [:]
            var latest: Date
        }
        guard !friends.isEmpty else { return [] }
        var candidates = own.filter { $0.isWanted || $0.visitCount > 0 || $0.place.isClosed }.map { Candidate(spot: $0.spot, own: $0, latest: $0.lastVisitAt ?? .distantPast) }
        for one in told where friends.contains(one.friend.id) {
            var index = candidates.firstIndex { candidate in candidate.own.map { one.spot.isSame(as: $0.place) } ?? one.spot.isSame(as: candidate.spot) }
            if index == nil {
                candidates.append(Candidate(spot: one.spot, latest: one.at))
                index = candidates.count - 1
            }
            guard let index else { continue }
            if one.isWant {
                candidates[index].wantedBy[one.friend.id] = one.friend
            } else {
                candidates[index].visitedBy[one.friend.id, default: (one.friend, 0)].count += 1
            }
            candidates[index].latest = max(candidates[index].latest, one.at)
        }

        func idea(_ candidate: Candidate) -> PlanIdea? {
            // Shut for good, also where a friend still talks of it.
            if candidate.own?.place.isClosed == true { return nil }
            func named(_ people: some Sequence<SocialProfile>) -> [SocialProfile] {
                people.sorted { ($0.displayName, $0.handle) < ($1.displayName, $1.handle) }
            }
            let isWanted = candidate.own?.isWanted == true, count = candidate.own?.visitCount ?? 0
            let regulars = named(candidate.visitedBy.values.filter { $0.count >= 2 }.map(\.profile))
            let reason: PlanIdea.Reason, about: [SocialProfile]
            if isWanted, !candidate.wantedBy.isEmpty {
                (reason, about) = (.bothWant, named(candidate.wantedBy.values))
            } else if !regulars.isEmpty {
                (reason, about) = (.theyKeepGoingBack, regulars)
            } else if count == 0, candidate.visitedBy.isEmpty, isWanted || !candidate.wantedBy.isEmpty {
                (reason, about) = (.newToAll, named(candidate.wantedBy.values))
            } else if count >= 2 {
                (reason, about) = (.youKeepGoingBack, [])
            } else {
                return nil
            }
            return PlanIdea(spot: candidate.spot, reason: reason, friends: about, own: candidate.own?.place)
        }

        return candidates
            .filter { isHere($0.spot, $0.own?.place) }
            .compactMap { candidate in idea(candidate).map { (idea: $0, latest: candidate.latest) } }
            .sorted { one, other in
                if one.idea.reason != other.idea.reason { return one.idea.reason < other.idea.reason }
                if one.idea.friends.count != other.idea.friends.count { return one.idea.friends.count > other.idea.friends.count }
                if one.latest != other.latest { return one.latest > other.latest }
                return one.idea.id.rawValue < other.idea.id.rawValue
            }
            .prefix(most)
            .map(\.idea)
    }
}

extension SocialStore {
    /// Up to six places around where the user is to propose to these friends:
    /// starter cities and every other town alike. See `planIdeas(for:own:in:)`.
    public func planIdeas(for friends: [SocialProfile.ID], own: [OwnPlace], around here: Surroundings, atlas: TownAtlas) async throws -> [PlanIdea] {
        PlanIdeas.best(for: Set(friends), told: try await toldPlaces(), own: own, around: here, atlas: atlas)
    }
}
