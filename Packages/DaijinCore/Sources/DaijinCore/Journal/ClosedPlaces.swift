import Foundation
import GRDB

/// What a pin on the map stands for.
public enum PinStanding: Hashable, Sendable {
    case visited
    /// On the "want to go" list and not visited yet.
    case saved
    /// Shut for good, whether or not the user has been there.
    case closed
}

extension MapPin {
    public var standing: PinStanding { place.isClosed ? .closed : visitCount > 0 ? .visited : .saved }
}

extension PlacePage {
    /// "Closed", "14 visits", "2024–2026": what is left to say about a place
    /// that shut. The years are those of the visits. Empty for one that is open.
    public func closedFacts(calendar: Calendar) -> [String] {
        guard place.isClosed else { return [] }
        let dates = visits.map { $0.localStart(in: calendar) }
        guard let first = dates.min(), let last = dates.max() else { return ["Closed"] }
        let years = (calendar.component(.year, from: first), calendar.component(.year, from: last))
        return ["Closed", visits.count == 1 ? "1 visit" : "\(visits.count) visits", years.0 == years.1 ? "\(years.0)" : "\(years.0)–\(years.1)"]
    }
}

extension JournalStore {
    /// The user knows the place has shut for good. Its visits stay as they are.
    /// A starter place enters the journal here, or nothing would remember it.
    @discardableResult
    public func closePlace(_ place: Place, now: Date = .now) async throws -> Place {
        try await writer.write { db in
            var kept = try Self.take(place, db)
            guard !kept.isClosed else { return kept }
            kept.closedAt = now
            try kept.update(db)
            // As the file has it, which keeps milliseconds.
            return try Place.fetchOne(db, key: kept.id) ?? kept
        }
    }

    /// It is open after all. Where it was on the "want to go" list, it is again.
    public func reopenPlace(_ id: Place.ID) async throws {
        try await writer.write { db in
            guard var place = try Place.fetchOne(db, key: id) else { throw JournalError.placeNotFound }
            place.closedAt = nil
            try place.update(db)
        }
    }

    public func closedPlaces() async throws -> [Place] {
        try await writer.read { db in try Place.filter(Column("closedAt") != nil).order(Column("name"), Column("id")).fetchAll(db) }
    }

    /// Places that shut before the user ever went, which `mapPins` leaves out.
    /// They stay on the map, so that they can be opened again.
    public func closedPins() async throws -> [MapPin] {
        let visited = Set(try await visits().compactMap(\.placeID))
        return try await closedPlaces().filter { !visited.contains($0.id) }.map {
            MapPin(place: $0, visitCount: 0, lastVisitAt: nil, thumbName: nil, isSaved: false, hasOnlyUnphotographedVisits: false)
        }
    }
}
