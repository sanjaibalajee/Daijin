import Foundation

/// The photos of one week on one sheet, offered when the week is over. A week
/// with fewer than three has none, and nothing says so.
public struct WeekSheet: Hashable, Sendable {
    public typealias Item = SharePhoto

    static let fewest = 3
    /// The hour on Sunday from which the week is as good as over.
    static let evening = 17

    public var interval: DateInterval
    /// Oldest first.
    public var items: [Item]

    public var held: [Item] { items.held }

    /// What the picture to share has on it: the week without "Only me", and
    /// with those of them the user put back.
    public func shared(puttingBack chosen: Set<Visit.ID>) -> [Item] {
        items.shared(puttingBack: chosen)
    }

    /// The week to offer: from Sunday at five until the end of Monday, the one
    /// from Monday to that Sunday, whatever day a calendar's week starts on.
    public static func offered(on now: Date, calendar: Calendar) -> DateInterval? {
        let today = calendar.startOfDay(for: now)
        let monday: Date? = switch calendar.component(.weekday, from: now) {
        case 1 where calendar.component(.hour, from: now) >= evening: calendar.date(byAdding: .day, value: -6, to: today)
        case 2: calendar.date(byAdding: .day, value: -7, to: today)
        default: nil
        }
        guard let monday, let end = calendar.date(byAdding: .day, value: 7, to: monday) else { return nil }
        return DateInterval(start: monday, end: end)
    }

    /// `nil` for too few photos.
    ///
    /// - Parameter calendar: The one `interval` is of.
    public init?(interval: DateInterval, visits: [Visit], places: [Place], calendar: Calendar = .current) {
        let names = Dictionary(places.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        self.interval = interval
        items = visits
            .filter { !$0.isDeleted && $0.isIn(interval, by: calendar) }
            .sorted { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
            .compactMap { visit in SharePhoto(visit, place: visit.placeID.flatMap { names[$0] }) }
        guard items.count >= Self.fewest else { return nil }
    }
}

extension JournalStore {
    public func weekSheet(in interval: DateInterval, calendar: Calendar = .current, records: JournalRecords? = nil) async throws -> WeekSheet? {
        let records = try await known(records)
        return WeekSheet(interval: interval, visits: records.visits, places: records.places, calendar: calendar)
    }
}
