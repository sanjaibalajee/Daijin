import Foundation
import GRDB

/// Where the user was around a moment, as far as their journal says.
///
/// For a payment or a photo without a location. A shop's name alone doesn't say
/// which town it is in: there is a "Geetha Cafe" in many, and Daijin's lists know
/// only one of them. So a starter place counts by its name only while the user is
/// known to be in its city.
public struct Whereabouts: Sendable {
    public enum Answer: Hashable, Sendable {
        case there
        case elsewhere
        case unknown
    }

    struct Sighting: Hashable, Sendable {
        var at: Date
        var spot: Coordinate
    }

    /// A visit says which town the user was in for this long before and after it.
    static let reach: TimeInterval = 3 * 86_400
    /// Between two visits elsewhere, each within this, nobody was back in between.
    static let clearReach: TimeInterval = 86_400
    /// Metres that no evening out covers.
    static let farAway = 100_000.0

    private(set) var sightings: [Sighting]
    private let homes: [Town]

    init(sightings: [Sighting], homes: [Town]) {
        self.sightings = sightings
        self.homes = homes
    }

    /// - Parameters:
    ///   - visits: Those with a photo, the user's own word or a tap's location
    ///     behind their place count. One made from a shop's name says nothing,
    ///     unless the user had said which place that shop is.
    ///   - homes: What the user named as home, or picked at the first launch.
    ///     Never one that was worked out.
    public init(visits: [Visit] = [], places: [Place] = [], homes: [Town] = []) {
        self.init(sightings: Self.sightings(in: visits, places: places) { $0 != nil && $0 != .name }, homes: homes)
    }

    /// - Parameter counts: Whether a visit made from a payment alone counts, by
    ///   how its place was found. One photographed since always does.
    static func sightings(in visits: [Visit], places: [Place], counting counts: (Visit.Placing?) -> Bool) -> [Sighting] {
        let spots = Dictionary(places.map { ($0.id, $0.coordinate) }, uniquingKeysWith: { first, _ in first })
        return visits.compactMap { visit in
            guard !visit.isDeleted, !visit.isAdopted || visit.moment != nil || counts(visit.placing) else { return nil }
            // Where the shutter was pressed is surer than the place chosen for it.
            return (visit.moment?.coordinate ?? visit.placeID.flatMap { spots[$0] }).map { Sighting(at: visit.startedAt, spot: $0) }
        }
    }

    mutating func add(_ more: [Sighting]) { sightings += more }

    private struct Near {
        var gap: TimeInterval
        var at: Date
        var spot: Coordinate
    }

    private func seen(around moment: Date, isTimeExact: Bool = true) -> [Near] {
        sightings.map { sighting -> Near in
            let gap = abs(sighting.at.timeIntervalSince(moment))
            return Near(gap: isTimeExact ? gap : max(0, gap - JournalKeeper.sameDay), at: sighting.at, spot: sighting.spot)
        }.filter { $0.gap <= Self.reach }
    }

    /// Whether the user was in this city then.
    ///
    /// The nearest visit of that day says so, and so do the ones before and after
    /// it where both were elsewhere. A visit days away on one side only says that
    /// they travelled, not when, so it neither takes them from home nor puts them
    /// in a city that isn't theirs. Without a home it is all there is to go by.
    ///
    /// More visits never turn `there` into `unknown`, only into `elsewhere`.
    /// `JournalKeeper` leaves a visit where it is on `unknown`, so with that the
    /// order visits arrive in would make a difference.
    ///
    /// - Parameter isTimeExact: `false` where only the day is known. Every visit
    ///   of that day is then as near as the next.
    public func isIn(_ city: City, at moment: Date, isTimeExact: Bool = true) -> Answer {
        func isThere(_ found: Near) -> Bool { City.containing(found.spot) == city }
        /// Whether the nearest of these was there. `nil` without any.
        func nearest(_ found: [Near]) -> Bool? {
            found.map(\.gap).min().map { least in found.allSatisfy { $0.gap > least || isThere($0) } }
        }
        let near = seen(around: moment, isTimeExact: isTimeExact)
        let thatDay = near.filter { $0.gap <= (isTimeExact ? JournalKeeper.sameDay : 0) }
        if let wasThere = nearest(thatDay) { return wasThere ? .there : .elsewhere }

        let before = near.filter { $0.at <= moment }, after = near.filter { $0.at > moment }
        let last = nearest(before), next = nearest(after)
        if last == false, next == false { return .elsewhere }

        let homeCities = homes.map { City.containing($0.centre) }
        // Somebody with a home in two towns may be in either.
        if !homeCities.isEmpty, homeCities.allSatisfy({ $0 == city }) { return .there }
        if !homeCities.isEmpty, !homeCities.contains(city) {
            return before.contains(where: isThere) && after.contains(where: isThere) ? .there : .unknown
        }
        if last == true || next == true { return .there }
        // They were there, and seen elsewhere since or before they came.
        return near.contains(where: isThere) ? .elsewhere : .unknown
    }

    /// Whether the user can't have been here then: they were far away within
    /// three hours of it, or on the day before and the day after as well.
    public func isClearlyAway(from spot: Coordinate, at moment: Date, isTimeExact: Bool = true) -> Bool {
        func isFar(_ found: [Sighting]) -> Bool { !found.isEmpty && found.allSatisfy { $0.spot.distance(to: spot) > Self.farAway } }
        let around = sightings.filter { abs($0.at.timeIntervalSince(moment)) <= Self.clearReach }
        if isTimeExact, let least = around.map({ abs($0.at.timeIntervalSince(moment)) }).min(), least <= JournalKeeper.joinWindow {
            return isFar(around.filter { abs($0.at.timeIntervalSince(moment)) == least })
        }
        let before = around.filter { $0.at <= moment }, after = around.filter { $0.at > moment }
        let last = before.map(\.at).max(), next = after.map(\.at).min()
        return isFar(before.filter { $0.at == last }) && isFar(after.filter { $0.at == next })
    }

    /// Whether a place can be the one a shop's name means, where nothing else
    /// says where the user is. `unknown` is a place to offer, never to take.
    ///
    /// - Parameter isAnswer: The user said before that this shop is that place.
    public func canBe(_ place: Place, isAnswer: Bool, at moment: Date) -> Answer {
        if !isAnswer, place.origin.seedID != nil, let city = place.city {
            let answer = isIn(city, at: moment)
            // At home by default, but last seen elsewhere: better asked.
            if answer == .there, let last = seen(around: moment).min(by: { $0.gap < $1.gap }), City.containing(last.spot) != city { return .unknown }
            return answer
        }
        return isClearlyAway(from: place.coordinate, at: moment) ? .elsewhere : .there
    }
}

extension JournalStore {
    public func whereabouts(homes: [Town] = []) async throws -> Whereabouts {
        let records = try await records()
        return Whereabouts(visits: records.visits, places: records.places, homes: homes)
    }
}

/// A tap whose location was not at the place its shop's name means.
///
/// The location itself is forgotten after two days. This stays, without saying
/// where the tap was, or the name alone would then place it there after all.
struct RuledOutPlace: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "ruledOutPlace"

    var sourceItemID: String
    var placeID: Place.ID
}

extension JournalStore {
    func ruledOutPlaces() async throws -> [RuledOutPlace] {
        try await writer.read { db in try RuledOutPlace.order(Column("sourceItemID"), Column("placeID")).fetchAll(db) }
    }

    func ruleOut(_ placeID: Place.ID, forTap sourceItemID: String) async throws {
        try await writer.write { db in try RuledOutPlace(sourceItemID: sourceItemID, placeID: placeID).insert(db, onConflict: .ignore) }
    }
}
