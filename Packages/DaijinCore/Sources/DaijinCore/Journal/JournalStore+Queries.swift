import Foundation
import GRDB

/// The cat sits here.
public struct LastVisit: Hashable, Sendable {
    public var place: Place
    public var visit: Visit
}

extension JournalStore {
    // MARK: - Map

    /// Every place the user visited or saved, in one city or everywhere. Most
    /// recently visited first, then saved places by name.
    public func mapPins(in city: City? = nil) async throws -> [MapPin] {
        try await writer.read { db in
            let places = try Place.fetchAll(db).filter { city == nil || $0.city == city }
            let visits = Dictionary(grouping: try Self.liveVisits(db).filter { $0.placeID != nil }) { $0.placeID! }
            let saved = Set(try SavedPlace.fetchAll(db).map(\.placeID))
            return places.compactMap { place -> MapPin? in
                let here = visits[place.id] ?? []
                let isSaved = saved.contains(place.id) && !place.isClosed
                guard !here.isEmpty || isSaved else { return nil }
                return MapPin(
                    place: place,
                    visitCount: here.count,
                    lastVisitAt: here.first?.startedAt,
                    thumbName: here.lazy.compactMap(\.moment?.thumbName).first,
                    isSaved: isSaved,
                    hasOnlyUnphotographedVisits: !here.isEmpty && here.allSatisfy { $0.moment == nil }
                )
            }
            .sorted {
                ($1.lastVisitAt ?? .distantPast, $0.place.name, $0.place.id.rawValue) < ($0.lastVisitAt ?? .distantPast, $1.place.name, $1.place.id.rawValue)
            }
        }
    }

    // MARK: - Place

    public func placePage(_ id: Place.ID) async throws -> PlacePage? {
        try await writer.read { db in
            guard let place = try Place.fetchOne(db, key: id) else { return nil }
            let visits = try Self.liveVisits(db, where: Column("placeID") == id)
            return PlacePage(
                place: place,
                isSaved: try !place.isClosed && SavedPlace.exists(db, key: id),
                visits: visits,
                firstVisitAt: visits.last?.startedAt,
                usual: Self.usual(in: visits),
                stamps: Stamp.stamps(from: visits)
            )
        }
    }

    /// What a visit that was just added earned.
    public func stampsEarned(by visitID: Visit.ID) async throws -> [Stamp] {
        try await writer.read { db in
            guard let placeID = try Visit.fetchOne(db, key: visitID)?.placeID else { return [] }
            return Stamp.earned(by: visitID, among: try Self.liveVisits(db, where: Column("placeID") == placeID))
        }
    }

    /// What the notes of these visits name most often, split where people put
    /// a comma or an "and". The newest spelling is the one shown.
    static func usual(in visits: [Visit], limit: Int = 4) -> [String] { dishes(in: visits).prefix(limit).map(\.text) }

    /// Everything the notes name and in how many visits, most often first.
    static func dishes(in visits: [Visit]) -> [(text: String, count: Int)] {
        var counts: [String: (count: Int, text: String, order: Int)] = [:]
        var order = 0
        for visit in visits.sorted(by: { $0.startedAt > $1.startedAt }) {
            let note = visit.note.replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive)
            // A dish named twice in one note is still one visit's worth.
            var seen: Set<String> = []
            for part in note.split(whereSeparator: { ",;&+/\n".contains($0) }) {
                let text = part.trimmingCharacters(in: .whitespaces)
                let key = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                counts[key, default: (0, text, order)].count += 1
                order += 1
            }
        }
        return counts.values.sorted { ($1.count, $0.order) < ($0.count, $1.order) }.map { ($0.text, $0.count) }
    }

    // MARK: - Journal

    /// The visits of a stretch of time by day, newest first. Visits whose place
    /// isn't known yet are in here too.
    public func journal(in interval: DateInterval, calendar: Calendar) async throws -> [JournalDay] {
        try await writer.read { db in
            let visits = try Self.liveVisits(db, in: interval)
            let places = Dictionary(uniqueKeysWithValues: try Place.fetchAll(db).map { ($0.id, $0) })
            let days = Dictionary(grouping: visits) { calendar.startOfDay(for: $0.startedAt) }
            return days.keys.sorted(by: >).map { day in
                JournalDay(date: day, rows: (days[day] ?? []).map { JournalRow(visit: $0, place: $0.placeID.flatMap { places[$0] }) })
            }
        }
    }

    public func journal(monthContaining date: Date, calendar: Calendar) async throws -> [JournalDay] {
        try await journal(in: Self.interval(of: .month, containing: date, calendar), calendar: calendar)
    }

    /// The newest visit with a place, as of `moment`.
    public func lastVisit(asOf moment: Date = .distantFuture) async throws -> LastVisit? {
        try await writer.read { db in
            guard let visit = try Self.liveVisits(db, where: Column("placeID") != nil && Column("startedAt") <= moment).first,
                  let place = try Place.fetchOne(db, key: visit.placeID) else { return nil }
            return LastVisit(place: place, visit: visit)
        }
    }

    /// Photos taken somewhere Daijin couldn't name, newest first.
    public func unplacedVisits() async throws -> [Visit] {
        try await writer.read { db in try Self.liveVisits(db, where: Column("placeID") == nil) }
    }

    // MARK: - Looking back

    public func weekSummary(containing date: Date, calendar: Calendar) async throws -> WeekSummary {
        let week = Self.interval(of: .weekOfYear, containing: date, calendar)
        return try await writer.read { db in
            let visits = try Self.liveVisits(db, in: week)
            return WeekSummary(
                interval: week,
                placeCount: Set(visits.compactMap(\.placeID)).count,
                newPlaceCount: try Self.newPlaces(db, in: week).count,
                visitIDs: visits.map(\.id)
            )
        }
    }

    public func recap(monthContaining date: Date, calendar: Calendar) async throws -> Recap {
        let month = Self.interval(of: .month, containing: date, calendar)
        return try await writer.read { db in
            let visits = try Self.liveVisits(db, in: month)
            let counts = Dictionary(grouping: visits.compactMap(\.placeID)) { $0 }.mapValues(\.count)
            let places = try Place.filter(Array(counts.keys).contains(Column("id"))).fetchAll(db)
            // Most visits first, and of two alike the one visited last.
            let latest = Dictionary(visits.compactMap { visit in visit.placeID.map { ($0, visit.startedAt) } }, uniquingKeysWith: max)
            let top = places
                .map { Recap.TopPlace(place: $0, visitCount: counts[$0.id] ?? 0) }
                .sorted {
                    ($1.visitCount, latest[$1.id] ?? .distantPast, $0.place.id.rawValue) < ($0.visitCount, latest[$0.id] ?? .distantPast, $1.place.id.rawValue)
                }
            return Recap(
                interval: month,
                visitCount: visits.count,
                placeCount: counts.count,
                newPlaceCount: try Self.newPlaces(db, in: month).count,
                topPlaces: Array(top.prefix(3)),
                neighbourhoodCount: Set(places.compactMap(\.neighbourhood)).count,
                visitIDs: visits.map(\.id)
            )
        }
    }

    // MARK: - Shared pieces

    /// Visits that weren't deleted, newest first.
    static func liveVisits(_ db: Database, where condition: (any SQLSpecificExpressible)? = nil) throws -> [Visit] {
        var request = Visit.filter(Column("deletedAt") == nil)
        if let condition { request = request.filter(condition) }
        return try request.order(Column("startedAt").desc, Column("createdAt").desc, Column("id")).fetchAll(db)
    }

    /// Half-open, like every period in Daijin.
    static func liveVisits(_ db: Database, in interval: DateInterval) throws -> [Visit] {
        try liveVisits(db, where: Column("startedAt") >= interval.start && Column("startedAt") < interval.end)
    }

    /// Places whose first visit ever falls in `interval`.
    private static func newPlaces(_ db: Database, in interval: DateInterval) throws -> [Place.ID] {
        try Place.ID.fetchAll(db, sql: """
            SELECT placeID FROM visit WHERE deletedAt IS NULL AND placeID IS NOT NULL
            GROUP BY placeID HAVING MIN(startedAt) >= ? AND MIN(startedAt) < ?
            """, arguments: [interval.start, interval.end])
    }

    private static func interval(of unit: Calendar.Component, containing date: Date, _ calendar: Calendar) -> DateInterval {
        guard let interval = calendar.dateInterval(of: unit, for: date) else {
            preconditionFailure("Every date belongs to a week and a month")
        }
        return interval
    }
}
