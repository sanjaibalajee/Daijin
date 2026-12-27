import Foundation

/// A photo from this day in an earlier month or year.
public struct PhotoMemory: Hashable, Sendable {
    public var visit: Visit
    public var monthsAgo: Int

    /// How far back a day is looked for, furthest first.
    static let spans = [60, 48, 36, 24, 12, 6, 3, 1]

    /// The oldest there is for `day`, and of that day the latest.
    public static func find(in visits: [Visit], on day: Date, calendar: Calendar) -> PhotoMemory? {
        PhotoDays(visits, calendar: calendar).memory(on: day)
    }

    /// The same for the days around `day`: a photo from within three days of it,
    /// the nearest day first. For a day `find` has nothing for.
    public static func findAround(in visits: [Visit], on day: Date, calendar: Calendar) -> PhotoMemory? {
        PhotoDays(visits, calendar: calendar).memory(around: day)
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

/// The visits with a photo by the day they were. Built once, it answers for a
/// week of days without going through every visit again.
public struct PhotoDays: Sendable {
    /// The latest visit of each day, by the day's first moment.
    private let latest: [Date: Visit]
    private let calendar: Calendar

    public init(_ visits: [Visit], calendar: Calendar) {
        self.calendar = calendar
        latest = Dictionary(
            visits.filter { $0.moment != nil && !$0.isDeleted }.map { (calendar.startOfDay(for: $0.localStart(in: calendar)), $0) },
            uniquingKeysWith: { $0.startedAt < $1.startedAt ? $1 : $0 }
        )
    }

    /// As `PhotoMemory.find`.
    public func memory(on day: Date) -> PhotoMemory? {
        for months in PhotoMemory.spans {
            guard let earlier = calendar.date(byAdding: .month, value: -months, to: day), isSameDate(earlier, day, monthsApart: months),
                  let visit = latest[calendar.startOfDay(for: earlier)] else { continue }
            return PhotoMemory(visit: visit, monthsAgo: months)
        }
        return nil
    }

    /// As `PhotoMemory.findAround`.
    public func memory(around day: Date) -> PhotoMemory? {
        for months in PhotoMemory.spans {
            guard let earlier = calendar.date(byAdding: .month, value: -months, to: day) else { continue }
            for step in [0, 1, -1, 2, -2, 3, -3] {
                guard let near = calendar.date(byAdding: .day, value: step, to: earlier), let visit = latest[calendar.startOfDay(for: near)] else { continue }
                return PhotoMemory(visit: visit, monthsAgo: months)
            }
        }
        return nil
    }

    /// The 31st has no day a month before in a month of 30, and the calendar
    /// gives its last one. Only 29 February is kept a day early in other years.
    private func isSameDate(_ earlier: Date, _ day: Date, monthsApart months: Int) -> Bool {
        let now = calendar.dateComponents([.month, .day], from: day)
        return calendar.component(.day, from: earlier) == now.day || months % 12 == 0 && now.month == 2 && now.day == 29
    }
}
