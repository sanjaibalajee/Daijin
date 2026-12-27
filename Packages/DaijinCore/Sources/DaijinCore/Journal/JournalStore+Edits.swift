import Foundation
import GRDB

extension Visit {
    /// Whether a photo may still be added: the visit has none and was on the
    /// day it is now. Photos are of the moment, never made up for later.
    public func canStillBePhotographed(on now: Date, calendar: Calendar) -> Bool {
        !isDeleted && moment == nil && startedAt <= now && calendar.isDate(startedAt, inSameDayAs: now)
    }
}

extension Place {
    /// The user put it in the journal themselves, so its name and spot are
    /// theirs to change. A starter place's are the catalogue's.
    public var isAddedByUser: Bool { origin.seedID == nil }
}

extension JournalStore {
    /// Says when a visit was. Never later than `latest`: a visit is something
    /// that happened.
    @discardableResult
    public func setStart(_ date: Date, for id: Visit.ID, latest: Date = .now, now: Date = .now) async throws -> Visit {
        try await change(id, now: now) { visit, _ in visit.startedAt = min(date, latest) }
    }

    /// Gives a visit of today the photo it hasn't got, with what the user said
    /// beside it. Refused for any other visit: see `canStillBePhotographed`.
    @discardableResult
    public func addPhoto(
        _ moment: Moment, to id: Visit.ID, at placeID: Place.ID?, note: String, with names: [String]? = nil, calendar: Calendar, now: Date = .now
    ) async throws -> Visit {
        let defaults = audienceDefaults
        return try await change(id, now: now) { visit, db in
            guard visit.canStillBePhotographed(on: now, calendar: calendar) else { throw JournalError.visitNotFound }
            let place = try placeID.flatMap { try Place.fetchOne(db, key: $0) }
            if placeID != nil, place == nil { throw JournalError.placeNotFound }
            visit.placeID = placeID
            visit.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            visit.moment = moment
            defaults.settle(&visit, at: place?.category)
            try Self.keep(moment, db)
            // Left out, whoever was named stays named.
            if let names { try Self.setCompanions(names, at: id, now: now, db) }
        }
    }

    /// Another name, kind or spot for a place the user added. Who sees its
    /// visits follows the kind, except where the user chose that.
    @discardableResult
    public func changePlace(_ place: Place, now: Date = .now) async throws -> Place {
        let defaults = audienceDefaults
        return try await writer.write { db in
            guard let old = try Place.fetchOne(db, key: place.id), old.isAddedByUser else { throw JournalError.placeNotFound }
            var changed = old
            changed.name = place.name
            changed.coordinate = place.coordinate
            changed.neighbourhood = place.neighbourhood
            changed.category = place.category
            changed.city = City.containing(place.coordinate)
            try changed.update(db)
            if old.category != changed.category { try Self.follow(defaults, at: place.id, from: old.category, to: changed.category, now: now, db) }
            return changed
        }
    }

    /// Takes a place the user added out of the journal, off the "want to go"
    /// list and out of the remembered shops. Its visits stay, without a place.
    /// Returns how many there are.
    @discardableResult
    public func removePlace(_ id: Place.ID, now: Date = .now) async throws -> Int {
        let defaults = audienceDefaults
        return try await writer.write { db in
            guard let place = try Place.fetchOne(db, key: id), place.isAddedByUser else { throw JournalError.placeNotFound }
            try Self.follow(defaults, at: id, from: place.category, to: nil, now: now, db)
            let visits = try Self.liveVisits(db, where: Column("placeID") == id).count
            // The visits let go of it, and its answers go with it.
            try place.delete(db)
            return visits
        }
    }

    private static func follow(
        _ defaults: AudienceDefaults, at id: Place.ID, from old: PlaceCategory, to new: PlaceCategory?, now: Date, _ db: Database
    ) throws {
        for var visit in try liveVisits(db, where: Column("placeID") == id) {
            defaults.settle(&visit, at: new, before: .some(old))
            visit.updatedAt = now
            try visit.update(db)
        }
    }
}
