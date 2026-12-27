import Foundation

/// A visit is on the day and at the hour the clock there showed. A dinner in
/// Singapore stays a dinner of that evening once the iPhone is home again.
extension Visit {
    /// The clock where the visit was, if that is known.
    public var timeZone: TimeZone? { offset.flatMap(TimeZone.init(secondsFromGMT:)) }

    /// Seconds from GMT. A restored file can hold any number, and no clock is
    /// further off than 18 hours.
    private var offset: Int? { utcOffset.flatMap { (-18 * 3_600...18 * 3_600).contains($0) ? $0 : nil } }

    /// `calendar` by the visit's own clock: for printing its day and hour, and
    /// for picking another.
    public func calendar(_ calendar: Calendar) -> Calendar {
        guard let timeZone else { return calendar }
        var own = calendar
        own.timeZone = timeZone
        return own
    }

    /// The year, month and day it was there.
    public func localDay(in calendar: Calendar) -> DateComponents {
        self.calendar(calendar).dateComponents([.year, .month, .day], from: startedAt)
    }

    /// The moment at which a clock in `calendar` shows what the one there did:
    /// for grouping by day, week, month or year. For anything else, such as how
    /// long ago it was, there is `startedAt`.
    public func localStart(in calendar: Calendar) -> Date {
        guard let offset else { return startedAt }
        let near = startedAt + Double(offset - calendar.timeZone.secondsFromGMT(for: startedAt))
        // Once more, for clocks that change between the two.
        return startedAt + Double(offset - calendar.timeZone.secondsFromGMT(for: near))
    }

    /// Whether the day it was there is in `interval`, which is of `calendar`. Half-open, like every period in Daijin.
    func isIn(_ interval: DateInterval, by calendar: Calendar) -> Bool {
        let start = localStart(in: calendar)
        return start >= interval.start && start < interval.end
    }

    /// The most two clocks on Earth are apart.
    static let widestClock: TimeInterval = 26 * 3_600
}
