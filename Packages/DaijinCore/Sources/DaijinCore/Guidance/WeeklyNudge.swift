import Foundation

/// The day and time the user picked for a weekly reminder.
public struct WeeklyNudge: Hashable, Codable, Sendable {
    /// As `Calendar` counts: 1 is Sunday.
    public var weekday: Int
    public var hour: Int
    public var minute: Int

    public init(weekday: Int, hour: Int, minute: Int) {
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
    }

    /// The evening of the week's last day, when there is a week to look at.
    public static func suggested(_ calendar: Calendar) -> WeeklyNudge {
        WeeklyNudge(weekday: (calendar.firstWeekday + 5) % 7 + 1, hour: 18, minute: 0)
    }
}

/// The reminders handed to iOS. One date each instead of one that repeats, so
/// that moving the day can't bring a second one in the same week.
public struct NudgePlan: Hashable, Codable, Sendable {
    /// How many weeks ahead. Opening the app adds more.
    public static let length = 12

    /// `nil` when reminders are off.
    public private(set) var nudge: WeeklyNudge?
    public private(set) var dates: [Date] = []
    /// When the latest one was due.
    public private(set) var last: Date?

    public init() {}

    public mutating func set(_ nudge: WeeklyNudge?, now: Date, calendar: Calendar) {
        last = dates.filter { $0 <= now }.max() ?? last
        self.nudge = nudge
        dates = []
        guard let nudge else { return }
        // A whole week of days after the latest one, whatever its time.
        let earliest = last.flatMap { calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: $0)) }
        var date = max(now, (earliest ?? now) - 1)
        let time = DateComponents(hour: nudge.hour, minute: nudge.minute, weekday: nudge.weekday)
        while dates.count < Self.length, let next = calendar.nextDate(after: date, matching: time, matchingPolicy: .nextTime) {
            dates.append(next)
            date = next
        }
    }
}
