import Foundation
import GRDB

extension Visit {
    /// Whether a photo may still be added: the visit has none and was on the
    /// day it is now. Photos are of the moment, never made up for later.
    public func canStillBePhotographed(on now: Date, calendar: Calendar) -> Bool {
        moment == nil && isStillToday(now, calendar)
    }

    /// Whether its photo may be taken again: it has one, and it is still the
    /// day it was.
    public func canStillBeRetaken(on now: Date, calendar: Calendar) -> Bool {
        moment != nil && isStillToday(now, calendar)
    }

    private func isStillToday(_ now: Date, _ calendar: Calendar) -> Bool {
        !isDeleted && startedAt <= now && calendar.isDate(startedAt, inSameDayAs: now)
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
    ///
    /// - Parameter isRetake: Takes the place of the photo there, whose files are
    ///   queued for sweeping.
    @discardableResult
    public func addPhoto(
        _ moment: Moment, to id: Visit.ID, at placeID: Place.ID?, note: String, with names: [String]? = nil, isRetake: Bool = false,
        calendar: Calendar, now: Date = .now
    ) async throws -> Visit {
        let defaults = audienceDefaults, offset = currentZone?().secondsFromGMT(for: now)
        return try await change(id, now: now) { visit, db in
            guard visit.canStillBePhotographed(on: now, calendar: calendar) || isRetake && visit.canStillBeRetaken(on: now, calendar: calendar)
            else { throw JournalError.visitNotFound }
            if let old = visit.moment { try Self.discard(old, keeping: moment, now: now, db) }
            let place = try placeID.flatMap { try Place.fetchOne(db, key: $0) }
            if placeID != nil, place == nil { throw JournalError.placeNotFound }
            visit.placeID = placeID
            visit.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            visit.moment = moment
            // The iPhone is there now, which a payment alone couldn't say.
            visit.utcOffset = offset ?? visit.utcOffset
            defaults.settle(&visit, at: place?.category)
            try Self.keep(moment, db)
            // Left out, whoever was named stays named.
            if let names { try Self.setCompanions(names, at: id, now: now, db) }
        }
    }

    /// Takes the photo off a visit, which stays. Friends lose the visit by that,
    /// as `SharePolicy` has it. The files are queued as for a deleted visit.
    public func removePhoto(from id: Visit.ID, now: Date = .now) async throws -> JournalUndo {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: id), !visit.isDeleted, let moment = visit.moment else { throw JournalError.visitNotFound }
            try Self.discard(moment, keeping: nil, now: now, db)
            visit.moment = nil
            visit.updatedAt = now
            try visit.update(db)
            return JournalUndo(visitID: id, step: .photoRemoved(moment))
        }
    }

    /// The photo is back on its visit, unless there is another by now or its
    /// files were named for removal.
    func putBack(_ moment: Moment, on id: Visit.ID, now: Date) async throws {
        try await writer.write { db in
            guard var visit = try Visit.fetchOne(db, key: id), !visit.isDeleted, visit.moment == nil else { throw JournalError.changedSinceUndo }
            if !moment.isSample {
                let names = Set([moment.fileName, moment.thumbName])
                let kept = try Int.fetchOne(
                    db, sql: "SELECT COUNT(*) FROM discardedFile WHERE name IN (?, ?) AND handedAt IS NULL", arguments: [moment.fileName, moment.thumbName]
                )
                guard kept == names.count else { throw JournalError.changedSinceUndo }
            }
            visit.moment = moment
            visit.updatedAt = now
            try visit.update(db)
            try Self.keep(moment, db)
        }
    }

    // MARK: - Added by hand

    /// What saying "I was here" came to.
    public struct AddedByHand: Sendable {
        public var visit: Visit
        /// `nil` when the visit was in the journal already.
        public var undo: JournalUndo?
    }

    /// The user was at `place`, and there is neither a photo nor a payment to
    /// say so. The place enters the journal by it. Never later than `latest`.
    ///
    /// A visit there from around then already is this one, and is returned as
    /// it is: within half an hour, or within the three hours in which
    /// `JournalKeeper` would take a payment's row for the same visit.
    public func addByHand(at place: Place, startedAt: Date, latest: Date = .now, now: Date = .now) async throws -> AddedByHand {
        let date = min(startedAt, latest)
        // One that is here already stays as the user has it.
        let placeID: Place.ID
        if let own = try await self.place(place.id) { placeID = own.id } else { placeID = try await upsertPlace(place).id }
        let there = try await writer.read { db in try Self.liveVisits(db, where: Column("placeID") == placeID) }
        let known = there
            .filter { abs($0.startedAt.timeIntervalSince(date)) <= ($0.isBare ? JournalKeeper.joinWindow : CaptureWindow.length) }
            .min { abs($0.startedAt.timeIntervalSince(date)) < abs($1.startedAt.timeIntervalSince(date)) }
        if let known { return AddedByHand(visit: known) }
        let visit = try await addVisit(at: placeID, startedAt: date, origin: .manual, now: now)
        return AddedByHand(visit: visit, undo: JournalUndo(visitID: visit.id, step: .added))
    }

    /// The visit the user added by hand here a little earlier today, still
    /// without a photo: one taken now is of that visit, not of another.
    public func addedByHand(at placeID: Place.ID, around date: Date, calendar: Calendar) async throws -> Visit? {
        try await writer.read { db in try Self.liveVisits(db, where: Column("placeID") == placeID) }
            .filter { $0.origin == .manual && abs($0.startedAt.timeIntervalSince(date)) <= JournalKeeper.joinWindow }
            .filter { $0.canStillBePhotographed(on: date, calendar: calendar) }
            .max { $0.startedAt < $1.startedAt }
    }

    /// Nothing is left behind, so that a payment it was tied to can be a visit
    /// by itself again. Not once the user gave it anything.
    func takeBackAdded(_ id: Visit.ID) async throws {
        try await writer.write { db in
            guard let visit = try Visit.fetchOne(db, key: id), visit.canGoAsAdded
            else { throw JournalError.changedSinceUndo }
            try visit.delete(db)
        }
    }

    /// Another name, kind or spot for a place the user added. Who sees the photos
    /// taken there follows the kind only where that is fewer people: the others
    /// were taken as "Only me", and nobody was asked.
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
            let before = visit.isAudienceChosen ? visit.audience : Visit.defaultAudience(at: old)
            defaults.settle(&visit, at: new, before: .some(old))
            if visit.moment != nil, visit.audience.reach > before.reach {
                visit.audience = before
                visit.isAudienceChosen = true
            }
            visit.updatedAt = now
            try visit.update(db)
        }
    }
}
