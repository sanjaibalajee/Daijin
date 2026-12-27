import Foundation

/// The photos of one week on one sheet, offered when the week is over. A week
/// with fewer than three has none, and nothing says so.
public struct WeekSheet: Hashable, Sendable {
    public struct Item: Identifiable, Hashable, Sendable {
        public var id: Visit.ID
        public var moment: Moment
        public var place: String?
        public var startedAt: Date
        /// The user keeps this visit from friends, or from all but the close ones, so it isn't on the picture to
        /// share unless they put it there.
        public var isOnlyMe: Bool
    }

    static let fewest = 3
    /// The hour on Sunday from which the week is as good as over.
    static let evening = 17

    public var interval: DateInterval
    /// Oldest first.
    public var items: [Item]

    public var held: [Item] { items.filter(\.isOnlyMe) }

    /// What the picture to share has on it: the week without "Only me", and
    /// with those of them the user put back.
    public func shared(puttingBack chosen: Set<Visit.ID>) -> [Item] {
        items.filter { !$0.isOnlyMe || chosen.contains($0.id) }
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
    public init?(interval: DateInterval, visits: [Visit], places: [Place]) {
        let names = Dictionary(places.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        self.interval = interval
        items = visits
            .filter { !$0.isDeleted && $0.startedAt >= interval.start && $0.startedAt < interval.end }
            .sorted { ($0.startedAt, $0.id.rawValue) < ($1.startedAt, $1.id.rawValue) }
            .compactMap { visit in
                visit.moment.map {
                    Item(id: visit.id, moment: $0, place: visit.placeID.flatMap { names[$0] }, startedAt: visit.startedAt, isOnlyMe: visit.audience != .friends)
                }
            }
        guard items.count >= Self.fewest else { return nil }
    }
}

extension JournalStore {
    public func weekSheet(in interval: DateInterval) async throws -> WeekSheet? {
        WeekSheet(interval: interval, visits: try await visits(), places: try await places())
    }
}
