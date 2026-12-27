import Foundation
import GRDB

/// Every visit and place, read once and handed to whatever needs them for the
/// same screen. Good until the journal changes.
public struct JournalRecords: Sendable {
    /// Newest first, without deleted ones.
    public var visits: [Visit]
    /// By name.
    public var places: [Place]

    public init(visits: [Visit], places: [Place]) {
        self.visits = visits
        self.places = places
    }

    var placesByID: [Place.ID: Place] { Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }

    /// The months with a visit in them, or a payment that still looks for its
    /// place, newest first. Visits count by the clock where they were.
    ///
    /// - Parameter payments: When those payments were: `EatingOutPayment.occurredAt`.
    public func months(alongside payments: [Date] = [], calendar: Calendar) -> [DateInterval] {
        let dates = visits.filter { !$0.isDeleted }.map { $0.localStart(in: calendar) } + payments
        return Set(dates.compactMap { calendar.dateInterval(of: .month, for: $0) }).sorted { $0.start > $1.start }
    }
}

extension JournalStore {
    /// Both in one step, so that every visit's place is among the places.
    public func records() async throws -> JournalRecords {
        try await writer.read { db in
            JournalRecords(
                visits: try Self.liveVisits(db),
                places: try Place.order(Column("name").collating(.localizedCaseInsensitiveCompare), Column("id")).fetchAll(db)
            )
        }
    }

    /// Those handed in, or read now.
    func known(_ records: JournalRecords?) async throws -> JournalRecords {
        if let records { return records }
        return try await self.records()
    }
}
