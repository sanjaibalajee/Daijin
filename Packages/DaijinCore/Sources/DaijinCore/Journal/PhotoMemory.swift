import Foundation

/// A photo from this day in an earlier month or year.
public struct PhotoMemory: Hashable, Sendable {
    public var visit: Visit
    public var monthsAgo: Int

    /// How far back a day is looked for, furthest first.
    static let spans = [60, 48, 36, 24, 12, 6, 3, 1]

    /// The oldest there is for `day`, and of that day the latest.
    public static func find(in visits: [Visit], on day: Date, calendar: Calendar) -> PhotoMemory? {
        for months in spans {
            guard let earlier = calendar.date(byAdding: .month, value: -months, to: day) else { continue }
            let there = visits.filter { $0.moment != nil && !$0.isDeleted && calendar.isDate($0.startedAt, inSameDayAs: earlier) }
            if let visit = there.max(by: { $0.startedAt < $1.startedAt }) { return PhotoMemory(visit: visit, monthsAgo: months) }
        }
        return nil
    }

    /// The same for the days around `day`: a photo from within three days of it,
    /// the nearest day first. For a day `find` has nothing for.
    public static func findAround(in visits: [Visit], on day: Date, calendar: Calendar) -> PhotoMemory? {
        let photographed = visits.filter { $0.moment != nil && !$0.isDeleted }
        for months in spans {
            guard let earlier = calendar.date(byAdding: .month, value: -months, to: day) else { continue }
            let near = photographed.compactMap { visit -> (visit: Visit, days: Int)? in
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: earlier), to: calendar.startOfDay(for: visit.startedAt)).day
                return days.flatMap { abs($0) <= 3 ? (visit, abs($0)) : nil }
            }
            if let best = near.min(by: { ($0.days, $1.visit.startedAt) < ($1.days, $0.visit.startedAt) }) {
                return PhotoMemory(visit: best.visit, monthsAgo: months)
            }
        }
        return nil
    }

    /// "A month ago", "2 years ago".
    public static func words(monthsAgo months: Int) -> String {
        switch months {
        case 1: "A month ago"
        case 12: "A year ago"
        case let months where months % 12 == 0: "\(months / 12) years ago"
        default: "\(months) months ago"
        }
    }
}
