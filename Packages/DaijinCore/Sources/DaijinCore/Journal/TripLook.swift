import Foundation
import GRDB

/// What the user made of a trip: a name of its own, and the photo it opens with.
public struct TripLook: Hashable, Sendable {
    public static let longestName = 40

    /// `nil` while it is called by its towns.
    public var name: String?
    /// The visit whose photo it is.
    public var cover: Visit.ID?
    /// The user has looked back on it since it ended.
    public var isSeen: Bool

    public static let none = TripLook(name: nil, cover: nil, isSeen: false)

    public init(name: String?, cover: Visit.ID?, isSeen: Bool) {
        self.name = name
        self.cover = cover
        self.isSeen = isSeen
    }
}

/// The row behind a `TripLook`. A trip is worked out from the visits each time
/// and is no row itself, so this hangs on its first visit, and remembers when
/// that was for the day somebody deletes it.
struct TripLookRow: Codable, Hashable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "tripLook"

    /// `Trip.id` as it was when this was written.
    var tripID: Visit.ID
    var startedAt: Date
    var name: String?
    var coverID: Visit.ID?
    var seenAt: Date?
    var changedAt: Date

    var isEmpty: Bool { name == nil && coverID == nil && seenAt == nil }
    var look: TripLook { TripLook(name: name, cover: coverID, isSeen: seenAt != nil) }

    /// The first visit may be another one by now: an earlier one was added, or
    /// the first was deleted. So any visit of the trip will do, and a row whose
    /// visit is gone belongs to the trip that was under way then.
    ///
    /// - Parameter live: The visits that are still there.
    static func of(_ trip: Trip, among rows: [TripLookRow], live: Set<Visit.ID>) -> TripLookRow? {
        if let exact = rows.first(where: { $0.tripID.rawValue == trip.id }) { return exact }
        let visits = Set(trip.stops.map(\.id))
        let oldestFirst = rows.sorted { ($0.startedAt, $0.tripID.rawValue) < ($1.startedAt, $1.tripID.rawValue) }
        if let held = oldestFirst.first(where: { visits.contains($0.tripID.rawValue) }) { return held }
        // The breakfast on the way there, deleted later, was a little before what is now the start.
        let span = trip.began - 86_400...max(trip.began, trip.ended)
        return oldestFirst.first { !live.contains($0.tripID) && span.contains($0.startedAt) }
    }
}

extension JournalStore {
    // MARK: - A trip's look

    /// What the user made of these trips, by `Trip.id`. One left as it came isn't in it.
    public func tripLooks(for trips: [Trip]) async throws -> [Trip.ID: TripLook] {
        try await writer.read { db in
            let rows = try TripLookRow.fetchAll(db)
            guard !rows.isEmpty else { return [:] }
            let live = try Self.liveIDs(db)
            return trips.reduce(into: [:]) { looks, trip in looks[trip.id] = TripLookRow.of(trip, among: rows, live: live)?.look }
        }
    }

    /// Calls a trip something. Nothing typed, or its own name again, and it goes by its towns.
    public func nameTrip(_ trip: Trip, _ typed: String, now: Date = .now) async throws {
        let line = String(PlainText.line(typed).prefix(TripLook.longestName)).trimmingCharacters(in: .whitespaces)
        let name = line.isEmpty || line == trip.name ? nil : line
        try await changeLook(of: trip, now: now) { $0.name = name }
    }

    /// The photo it opens with. `nil` leaves it to Daijin again.
    public func setTripCover(_ visit: Visit.ID?, for trip: Trip, now: Date = .now) async throws {
        try await changeLook(of: trip, now: now) { $0.coverID = visit }
    }

    /// The user looked back on it, so it needn't be offered again.
    public func sawTrip(_ trip: Trip, now: Date = .now) async throws {
        try await changeLook(of: trip, now: now) { $0.seenAt = $0.seenAt ?? now }
    }

    private func changeLook(of trip: Trip, now: Date, _ change: @escaping @Sendable (inout TripLookRow) -> Void) async throws {
        let first = Visit.ID(trip.id)
        try await writer.write { db in
            let live = try Self.liveIDs(db)
            // Deleted while its page was open.
            guard live.contains(first) else { throw JournalError.visitNotFound }
            let old = TripLookRow.of(trip, among: try TripLookRow.fetchAll(db), live: live)
            var row = old ?? TripLookRow(tripID: first, startedAt: trip.began, changedAt: now)
            row.tripID = first
            row.startedAt = trip.began
            row.changedAt = now
            change(&row)
            if let old { _ = try old.delete(db) }
            if !row.isEmpty { try row.insert(db) }
        }
    }

    private static func liveIDs(_ db: Database) throws -> Set<Visit.ID> {
        Set(try Visit.ID.fetchAll(db, sql: "SELECT id FROM visit WHERE deletedAt IS NULL"))
    }
}

extension Trip {
    /// It has ended: the user is home again, or hasn't been anywhere for so
    /// long that the next visit away would begin another one.
    public func isOver(on now: Date) -> Bool { !isOngoing || now.timeIntervalSince(ended) > Travels.longestPause }
}

extension Travels {
    /// How long after its end a trip is offered to look back on.
    static let lookingBack: TimeInterval = 14 * 86_400

    /// The trip that has just ended.
    public func justBack(on now: Date) -> Trip? {
        trips.first.flatMap { $0.ended <= now && $0.isOver(on: now) && now.timeIntervalSince($0.ended) <= Self.lookingBack ? $0 : nil }
    }

    /// Trips with a day in this stretch of time, newest first.
    public func trips(during interval: DateInterval) -> [Trip] {
        trips.filter { trip in trip.stops.contains { $0.clock >= interval.start && $0.clock < interval.end } }
    }

    /// Trips that began in it, so one over New Year is in one year only.
    public func trips(beginningIn interval: DateInterval) -> [Trip] {
        trips.filter { $0.start >= interval.start && $0.start < interval.end }
    }

    /// Towns away from home visited in it, the one with the newest visit first.
    public func away(during interval: DateInterval) -> [Town] {
        away.filter { page in page.stops.contains { $0.clock >= interval.start && $0.clock < interval.end } }.map(\.town)
    }

    public func trips(to town: Town.ID) -> [Trip] { trips.filter { $0.towns.contains { $0.id == town } } }
}
