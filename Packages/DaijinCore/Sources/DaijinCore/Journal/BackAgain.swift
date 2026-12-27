import Foundation
import GRDB

/// "Back after 8 months", when the user returns to a place they used to go to.
/// Said on returning and at no other time: being away is never mentioned.
public enum BackAgain {
    /// Shorter than this is just the next visit.
    static let leastDays = 60
    /// Visits before this one that make it a place to come back to.
    static let leastVisits = 3

    /// - Parameters:
    ///   - visits: The journal's, of any place, deleted ones too.
    ///   - visitID: The visit this is about, when it has a row already.
    public static func words(at placeID: Place.ID, on date: Date, leavingOut visitID: Visit.ID? = nil, among visits: [Visit], calendar: Calendar) -> String? {
        let there = visits.filter { !$0.isDeleted && $0.placeID == placeID && $0.id != visitID }
        // A visit written down for later than this one means the user has been back already.
        guard there.count >= leastVisits, let newest = there.max(by: { $0.startedAt < $1.startedAt }), newest.startedAt < date else { return nil }
        let last = newest.localStart(in: calendar)
        guard let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: date)).day, days >= leastDays
        else { return nil }
        return "Back after \(length(from: last, to: date, days: days, calendar))"
    }

    /// Whole years, and below that the nearest month.
    private static func length(from last: Date, to date: Date, days: Int, _ calendar: Calendar) -> String {
        let years = calendar.dateComponents([.year], from: last, to: date).year ?? 0
        if years > 0 { return years == 1 ? "a year" : "\(years) years" }
        return "\(min(max(Int((Double(days) / 30.44).rounded()), 2), 11)) months"
    }
}

extension JournalStore {
    /// What to say on returning to a place at `date`, or `nil`.
    public func backAgain(at placeID: Place.ID, on date: Date, leavingOut visitID: Visit.ID? = nil, calendar: Calendar) async throws -> String? {
        BackAgain.words(
            at: placeID, on: date, leavingOut: visitID, among: try await writer.read { db in try Self.liveVisits(db, where: Column("placeID") == placeID) },
            calendar: calendar
        )
    }
}
